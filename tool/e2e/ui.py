#!/usr/bin/env python3
"""Reads the app's screen from a uiautomator dump, for tool/e2e's scripts.

  python3 -I tool/e2e/ui.py find DUMP [--lang en|de] TEXT...
  python3 -I tool/e2e/ui.py fields [--enabled] DUMP
  python3 -I tool/e2e/ui.py point DUMP TEXT...
  python3 -I tool/e2e/ui.py has-app-text DUMP
  python3 -I tool/e2e/ui.py scan DUMP DENSITY
  python3 -I tool/e2e/ui.py string LANG KEY
  python3 -I tool/e2e/ui.py keys KEY...
  python3 -I tool/e2e/ui.py demo-titles
  python3 -I tool/e2e/ui.py demo-column INDEX
  python3 -I tool/e2e/ui.py --self-test

find exits 0 when a node of the app shows one of the TEXTs: a message key of
app/lib/l10n/arb in English and German (or only --lang), or "=" and a literal
text. A message counts by its longest part without placeholders, dashes,
apostrophes and ellipses, which the screen may render differently. A message
the German file lacks counts by its English text, which the app then shows.
point prints the center "x y" of the first node of the app that find would
match, for `adb shell input tap`, and exits 1 when there is none.
fields prints the value of each text field (or each one that takes input)
and exits 1 when there is none; has-app-text exits 0 when any node of the
app has a text (Flutter builds its accessibility tree only once asked, so
an early dump can have none); string prints one message; keys fails unless
every KEY has a usable text in both languages; demo-titles prints the
titles of the open tasks of tool/seed_demo_data.py in both languages, and
demo-column the titles of one column of its board.
scan prints, one per line, what the Accessibility Scanner would flag among
the app's targets (its clickable or long-clickable nodes) and exits 1 when
there is any: a target without a name of its own or of a node inside it (a
text field or a WebView aside), a target smaller than 48 × 48 dp at DENSITY dpi that no edge of the screen or
of a scroll view cuts off, and two targets with the same name and place.
"""
import contextlib
import importlib.util
import io
import json
import os
import re
import sys
import tempfile
import xml.etree.ElementTree as ElementTree

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ARB = os.path.join(ROOT, 'app', 'lib', 'l10n', 'arb', 'app_{}.arb')
LANGUAGES = ('en', 'de')
TEMPLATE = 'en'
BOUNDS = re.compile(r'^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$')
PACKAGE = 'io.vikunja.app'
BREAKS = re.compile('\\{[^}]*\\}|[—–\'’…“”„]')
MIN_FRAGMENT = 6
MIN_TARGET_DP = 48
# Flutter puts a text field's label and hint into the node's hint text, which
# the dump leaves out, so an empty field shows no name; its label is for the
# route sweep. The dump holds none of the description editor's WebView either,
# and whether TalkBack enters it is for the TalkBack pass.
UNNAMED_TARGETS = ('android.widget.EditText', 'android.webkit.WebView')
_arb_cache = {}


class UsageError(Exception):
    pass


def normal(text):
    return ' '.join(text.split())


def arb(lang):
    if lang not in _arb_cache:
        with open(ARB.format(lang), encoding='utf-8') as file:
            _arb_cache[lang] = json.load(file)
    return _arb_cache[lang]


def message(lang, key):
    value = arb(lang).get(key)
    if value is None and lang != TEMPLATE and not key.startswith('@'):
        value = arb(TEMPLATE).get(key)
    if not isinstance(value, str) or key.startswith('@'):
        raise UsageError(f'no message {key} in app_{lang}.arb')
    return value


def fragment(text):
    return max((normal(part).strip(' .,:;') for part in BREAKS.split(text)), key=len)


def wanted_texts(arguments, languages):
    wanted = []
    for argument in arguments:
        if argument.startswith('='):
            wanted.append(normal(argument[1:]))
        else:
            wanted.extend(fragment(message(lang, argument)) for lang in languages)
    return [text for text in wanted if text]


def app_nodes(path):
    try:
        nodes = list(ElementTree.parse(path).iter('node'))
    except (OSError, ElementTree.ParseError):
        return []
    return [node for node in nodes if node.get('package') == PACKAGE]


def app_texts(path):
    return [text for node in app_nodes(path) for text in node_texts(node)]


def node_texts(node):
    return [value for value in (normal(node.get(attribute) or '') for attribute in ('text', 'content-desc')) if value]


def wanted_from(arguments):
    languages = LANGUAGES
    if arguments[:1] == ['--lang']:
        if len(arguments) < 2 or arguments[1] not in LANGUAGES:
            raise UsageError('--lang takes en or de')
        languages, arguments = (arguments[1],), arguments[2:]
    if not arguments:
        raise UsageError('find needs a text')
    return wanted_texts(arguments, languages)


def find(path, arguments):
    wanted = wanted_from(arguments)
    texts = app_texts(path)
    return any(text in shown for text in wanted for shown in texts)


def bounds_of(node):
    bounds = BOUNDS.match(node.get('bounds') or '')
    return tuple(map(int, bounds.groups())) if bounds else None


def point(path, arguments):
    """The center of the first node of the app showing one of the texts."""
    wanted = wanted_from(arguments)
    for node in app_nodes(path):
        bounds = bounds_of(node)
        if bounds and any(text in shown for text in wanted for shown in node_texts(node)):
            left, top, right, bottom = bounds
            return (left + right) // 2, (top + bottom) // 2
    return None


def is_target(node):
    return node.get('clickable') == 'true' or node.get('long-clickable') == 'true'


def spoken_name(node):
    return ' '.join(node_texts(node) or [text for inner in node.iter('node') for text in node_texts(inner)])


def cut_off(box, frames, axis):
    """Whether an edge of the screen or of a scroll view cuts the box along
    the axis, 0 across and 1 down."""
    return any(box[axis] <= frame[axis] or box[axis + 2] >= frame[axis + 2] for frame in frames)


def scan(path, density):
    try:
        root = ElementTree.parse(path).getroot()
    except (OSError, ElementTree.ParseError) as error:
        raise UsageError(f'cannot read {path}: {error}') from error
    parents = {child: parent for parent in root.iter() for child in parent}
    boxes = [box for box in map(bounds_of, root.iter('node')) if box]
    if not boxes:
        return []
    screen = (min(box[0] for box in boxes), min(box[1] for box in boxes),
              max(box[2] for box in boxes), max(box[3] for box in boxes))
    # Bounds are whole pixels, so a 48 dp target may come out a pixel short.
    least = MIN_TARGET_DP * density / 160 - 1
    findings, places = [], {}
    for node in root.iter('node'):
        box = bounds_of(node)
        if node.get('package') != PACKAGE or not is_target(node) or not box or box[0] >= box[2] or box[1] >= box[3]:
            continue
        name = spoken_name(node)
        where = f'"{name}" at {node.get("bounds")}' if name else f'{node.get("class")} at {node.get("bounds")}'
        if not name and node.get('class') not in UNNAMED_TARGETS:
            findings.append(f'a target without a name: {where}')
        width, height = box[2] - box[0], box[3] - box[1]
        if width < least or height < least:
            frames, ancestor = [screen], parents.get(node)
            while ancestor is not None:
                if ancestor.get('scrollable') == 'true' and bounds_of(ancestor):
                    frames.append(bounds_of(ancestor))
                ancestor = parents.get(ancestor)
            if (width < least and not cut_off(box, frames, 0)) or (height < least and not cut_off(box, frames, 1)):
                findings.append(f'a target of {width * 160 / density:.0f} × {height * 160 / density:.0f} dp: {where}')
        if name:
            places.setdefault((name, box), []).append(where)
    findings.extend(f'{len(same)} targets with the same name and place: {same[0]}'
                    for same in places.values() if len(same) > 1)
    return findings


def fields(path, enabled_only=False):
    return [normal(node.get('text') or '') for node in app_nodes(path)
            if node.get('class') == 'android.widget.EditText'
            and (not enabled_only or node.get('enabled') == 'true')]


def check_keys(keys):
    for key in keys:
        for lang in LANGUAGES:
            if len(fragment(message(lang, key))) < MIN_FRAGMENT:
                raise UsageError(f'{key} in app_{lang}.arb is too short to find on the screen')


def seed_module():
    spec = importlib.util.spec_from_file_location('seed_demo_data', os.path.join(ROOT, 'tool', 'seed_demo_data.py'))
    seed = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(seed)
    return seed


def demo_titles():
    seed = seed_module()
    return [texts[key] for texts in seed.TEXTS.values()
            for _, key, _, _, fields_ in seed.TASKS if not fields_.get('done')]


def demo_column(index):
    seed = seed_module()
    try:
        return [texts['columns'][index] for texts in seed.TEXTS.values()]
    except IndexError as error:
        raise UsageError(f'the demo board has no column {index}') from error


def self_test():
    assert fragment('Keeping you signed in to {host}…') == 'Keeping you signed in to'
    assert fragment('Deine Anmeldung bei {host} wird übernommen …') == 'Deine Anmeldung bei'
    assert fragment("It replaces the previous app on this device, and you're still signed in.") == \
        'It replaces the previous app on this device, and you'
    dump = ('<?xml version="1.0" encoding="UTF-8"?><hierarchy rotation="0">'
            '<node class="android.widget.FrameLayout" package="com.android.systemui" text="This is the new Vikunja app"/>'
            '<node class="android.view.View" package="io.vikunja.app" text="" '
            'content-desc="Das ist die neue Vikunja-App&#10;Sie ersetzt die bisherige App auf diesem Gerät. '
            'Dein Server ist schon eingetragen – melde dich noch einmal an, um weiterzumachen."/>'
            '<node class="android.widget.EditText" package="io.vikunja.app" enabled="false" '
            'text="http://localhost:34527"/>'
            '<node class="android.widget.EditText" package="io.vikunja.app" enabled="true" text=""/>'
            '<node class="android.widget.Button" package="com.android.systemui" text="No thanks" '
            'bounds="[0,0][10,10]"/>'
            '<node class="android.widget.Button" package="io.vikunja.app" content-desc="No thanks" '
            'bounds="[100,1800][420,1944]"/>'
            '</hierarchy>')
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, 'dump.xml')
        with open(path, 'w', encoding='utf-8') as file:
            file.write(dump)
        assert find(path, ['previousAppNoteTitle'])
        assert find(path, ['--lang', 'de', 'previousAppNoteSignInAgain'])
        assert not find(path, ['--lang', 'en', 'previousAppNoteTitle'])
        assert not find(path, ['previousAppNoteSignedIn'])
        assert find(path, ['=localhost:34527'])
        assert point(path, ['crashReportsQuestionDecline']) == (260, 1872)
        assert point(path, ['=localhost:34527']) is None, 'a node without bounds'
        assert point(path, ['crashReportsQuestionAllow']) is None
        with contextlib.redirect_stdout(io.StringIO()) as printed:
            assert main(['point', path, 'crashReportsQuestionDecline']) == 0
        assert printed.getvalue() == '260 1872\n'
        assert fields(path) == ['http://localhost:34527', '']
        assert fields(path, enabled_only=True) == ['']
        with contextlib.redirect_stdout(io.StringIO()):
            assert main(['fields', '--enabled', path]) == 0
            assert main(['fields', os.path.join(folder, 'missing.xml')]) == 1
        assert app_texts(os.path.join(folder, 'missing.xml')) == []
    _arb_cache['de'] = {'onlyEnglish': None}
    _arb_cache['en'] = {'onlyEnglish': 'Only in English'}
    assert message('de', 'onlyEnglish') == 'Only in English', 'falls back to the English as the app does'
    _arb_cache.clear()
    titles = demo_titles()
    assert 'Pay the rent' in titles and 'Miete überweisen' in titles and 'Send the kickoff notes' not in titles
    assert demo_column(0) == ['Offen', 'To do'] and demo_column(-1) == ['Erledigt', 'Done']
    self_test_scan()
    print('ui.py self-test passed')
    return 0


def self_test_scan():
    # At 420 dpi 48 dp are 126 px.
    def target(bounds, desc='', cls='android.view.View', package=PACKAGE, clickable='true', inner=''):
        return (f'<node class="{cls}" package="{package}" clickable="{clickable}" content-desc="{desc}" '
                f'bounds="{bounds}">{inner}</node>')

    dump = ''.join((
        '<?xml version="1.0" encoding="UTF-8"?><hierarchy rotation="0">',
        f'<node class="android.widget.FrameLayout" package="{PACKAGE}" bounds="[0,0][1080,2400]">',
        target('[0,100][126,226]', 'Close'),
        target('[900,100][1025,225]', 'Rounded down'),
        target('[200,100][326,226]', cls='android.widget.Button'),
        target('[400,100][800,226]', inner=f'<node class="android.view.View" package="{PACKAGE}" '
                                           'content-desc="Fix the dishwasher" bounds="[420,110][780,216]"/>'),
        target('[100,300][300,405]', 'Project'),
        f'<node class="android.view.View" package="{PACKAGE}" scrollable="true" bounds="[0,500][1080,1500]">',
        target('[0,500][1080,560]', 'Cut off by the list'),
        target('[0,700][1080,900]', 'Dismiss'),
        target('[0,700][1080,900]', 'Dismiss'),
        target('[0,1000][1080,1200]', 'Dismiss'),
        '</node>',
        target('[0,1600][1080,2000]', cls='android.webkit.WebView'),
        f'<node class="android.widget.EditText" package="{PACKAGE}" text="" clickable="true" content-desc="" '
        'bounds="[42,2180][900,2306]"/>',
        target('[0,0][10,10]', package='com.android.systemui'),
        f'<node class="android.view.View" package="{PACKAGE}" clickable="false" long-clickable="true" '
        'content-desc="Hold" bounds="[0,2100][126,2160]"/>',
        target('[0,2350][1080,2400]', 'Cut off by the screen'),
        target('[300,2300][400,2400]', 'Narrow at the edge'),
        target('[500,2300][600,2300]', 'Not on the screen'),
        '</node></hierarchy>'))
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, 'scan.xml')
        with open(path, 'w', encoding='utf-8') as file:
            file.write(dump)
        assert scan(path, 420) == [
            'a target without a name: android.widget.Button at [200,100][326,226]',
            'a target of 76 × 40 dp: "Project" at [100,300][300,405]',
            'a target of 48 × 23 dp: "Hold" at [0,2100][126,2160]',
            'a target of 38 × 38 dp: "Narrow at the edge" at [300,2300][400,2400]',
            '2 targets with the same name and place: "Dismiss" at [0,700][1080,900]',
        ], scan(path, 420)
        assert scan(path, 320) == [
            'a target without a name: android.widget.Button at [200,100][326,226]',
            'a target of 63 × 30 dp: "Hold" at [0,2100][126,2160]',
            '2 targets with the same name and place: "Dismiss" at [0,700][1080,900]',
        ], scan(path, 320)
        with contextlib.redirect_stdout(io.StringIO()) as printed:
            assert main(['scan', path, '420']) == 1
        assert printed.getvalue().startswith('a target without a name: android.widget.Button')
        clean = os.path.join(folder, 'clean.xml')
        with open(clean, 'w', encoding='utf-8') as file:
            file.write(f'<hierarchy>{target("[0,0][126,126]", "Close")}</hierarchy>')
        with contextlib.redirect_stdout(io.StringIO()) as printed:
            assert main(['scan', clean, '420']) == 0
        assert printed.getvalue() == ''
        for density in ('0', 'x'):
            try:
                main(['scan', clean, density])
                raise AssertionError(f'density {density}')
            except UsageError:
                pass


def main(arguments):
    if arguments == ['--self-test']:
        return self_test()
    command, rest = (arguments[0], arguments[1:]) if arguments else ('', [])
    if command == 'find' and rest:
        return 0 if find(rest[0], rest[1:]) else 1
    if command == 'point' and len(rest) >= 2:
        found = point(rest[0], rest[1:])
        if found is None:
            return 1
        print(*found)
        return 0
    if command == 'fields' and rest and len(rest) == 1 + (rest[0] == '--enabled'):
        values = fields(rest[-1], rest[0] == '--enabled')
        for value in values:
            print(value)
        return 0 if values else 1
    if command == 'has-app-text' and len(rest) == 1:
        return 0 if app_texts(rest[0]) else 1
    if command == 'scan' and len(rest) == 2:
        if not rest[1].isdigit() or int(rest[1]) == 0:
            raise UsageError(f'the density is a number of dpi, not {rest[1]}')
        findings = scan(rest[0], int(rest[1]))
        for finding in findings:
            print(finding)
        return 1 if findings else 0
    if command == 'demo-column' and len(rest) == 1 and re.fullmatch(r'-?\d+', rest[0]):
        print('\n'.join(demo_column(int(rest[0]))))
        return 0
    if command == 'string' and len(rest) == 2 and rest[0] in LANGUAGES:
        print(message(rest[0], rest[1]))
        return 0
    if command == 'keys' and rest:
        check_keys(rest)
        return 0
    if command == 'demo-titles' and not rest:
        print('\n'.join(demo_titles()))
        return 0
    raise UsageError('see the usage at the top of tool/e2e/ui.py')


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except UsageError as error:
        print(f'error: {error}', file=sys.stderr)
        sys.exit(2)
