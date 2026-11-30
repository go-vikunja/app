#!/usr/bin/env python3
"""Fails when the app's exported Android components differ from ALLOWED or its
requested permissions from PERMISSIONS.

Reads the merged release manifest, so the plugins' components count too
(after `flutter build apk --release`):

  python3 -I tool/check_exported_components.py [manifest]
  python3 -I tool/check_exported_components.py --self-test

Default manifest:
  app/build/app/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml

A component counts as exported with android:exported="true", or with an
intent filter and no android:exported="false"; any other exported value
(a resource reference) fails. Each entry pins what another app or a web page
can reach: the permission that guards it, and each intent filter on its own,
with its actions, categories and every attribute of its data elements. Any
addition, removal or change fails: review what the new manifest exposes,
then update ALLOWED (--print shows the found entries in its format). Also
asserts that backups stay off (allowBackup="false" and the data extraction
rules), that no Sentry component is left to start with the app and its
meta-data keep it from starting on its own and from collecting network
breadcrumbs, with no other io.sentry.* meta-data anywhere: crash reports
start only once the user allows them, with the app's options (decision log:
Diagnostics). It also reads the app's network security config: Sentry's hosts
take https and the system's CAs only. The permissions the manifest requests,
with their maxSdkVersion, must equal PERMISSIONS and its required features
FEATURES, which --print lists too, so that a plugin cannot add one unseen: Play
restricts some, and the store answers rely on their absence
(docs/store-listing.md). --self-test checks the checker against manifests made
from ALLOWED, PERMISSIONS and FEATURES and configs made from the app's.
"""
import os
import sys
import xml.etree.ElementTree as ElementTree

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_MANIFEST = os.path.join(
    ROOT, 'app/build/app/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml')
ANDROID = '{http://schemas.android.com/apk/res/android}'
COMPONENTS = ('activity', 'activity-alias', 'receiver', 'service', 'provider')
RULES = '@xml/data_extraction_rules'
NETWORK_CONFIG_REFERENCE = '@xml/network_security_config'
# sentry_flutter starts Sentry from Dart; the SDK's own providers would run at
# every start, SentryInitProvider would initialise it
# (decision log: Diagnostics).
SENTRY_PREFIX = 'io.sentry.'
SENTRY_META_DATA = {
    'io.sentry.auto-init': 'false',
    'io.sentry.breadcrumbs.network-events': 'false',
}
NETWORK_CONFIG = os.path.join(ROOT, 'app/android/app/src/main/res/xml/network_security_config.xml')
SENTRY_DOMAIN = 'sentry.io'

APP = 'io.vikunja.app'
SCHEME = 'vikunja-io.vikunja.app'
VIEW = 'android.intent.action.VIEW'
DEFAULT = 'android.intent.category.DEFAULT'
BROWSABLE = 'android.intent.category.BROWSABLE'
APPWIDGET_UPDATE = 'android.appwidget.action.APPWIDGET_UPDATE'
PERMISSION_TAGS = ('uses-permission', 'uses-permission-sdk-23')


def intent_filter(actions=(), categories=(), data=()):
    return (tuple(sorted(actions)), tuple(sorted(categories)),
            tuple(sorted(tuple(sorted(d.items())) for d in data)))


def entry(permission=None, filters=()):
    return (permission, tuple(sorted(filters)))


# (tag, name) -> entry. The app's own entry points first, then the plugins'.
ALLOWED = {
    # The launcher activity; Flutter routes the data of any intent sent to
    # it, which the router drops unless it is on the app's scheme (G1).
    ('activity', f'{APP}.MainActivity'): entry(filters=[
        intent_filter(['android.intent.action.MAIN'], ['android.intent.category.LAUNCHER'])]),
    ('activity', f'{APP}.TaskLinkActivity'): entry(filters=[
        intent_filter([VIEW], [BROWSABLE, DEFAULT], [{'scheme': SCHEME, 'host': 'task'}])]),
    ('activity', f'{APP}.ShareTargetActivity'): entry(filters=[
        intent_filter(['android.intent.action.SEND'], [DEFAULT],
                      [{'mimeType': '*/*'}, {'mimeType': 'image/*'}, {'mimeType': 'text/*'},
                       {'mimeType': 'video/*'}]),
        intent_filter(['android.intent.action.SEND_MULTIPLE'], [DEFAULT],
                      [{'mimeType': '*/*'}, {'mimeType': 'image/*'}, {'mimeType': 'video/*'}])]),
    ('activity', 'com.linusu.flutter_web_auth_2.CallbackActivity'): entry(filters=[
        intent_filter([VIEW], [BROWSABLE, DEFAULT],
                      [{'scheme': SCHEME, 'host': 'oauth', 'path': '/callback'}])]),
    # The launcher's widget setup; it checks that the id is one of the
    # app's widgets before it opens anything.
    ('activity', f'{APP}.widgets.WidgetConfigureActivity'): entry(filters=[
        intent_filter(['android.appwidget.action.APPWIDGET_CONFIGURE'])]),
    # The system sends APPWIDGET_UPDATE; any app can too, which only redraws.
    ('receiver', f'{APP}.widgets.TasksWidgetReceiver'): entry(filters=[intent_filter([APPWIDGET_UPDATE])]),
    ('receiver', f'{APP}.widgets.QuickAddWidgetReceiver'): entry(filters=[intent_filter([APPWIDGET_UPDATE])]),
    # The previous app's provider, kept for the widgets placed with it.
    ('receiver', f'{APP}.widget.AppWidgetReciever'): entry(filters=[intent_filter([APPWIDGET_UPDATE])]),
    # Bound by the system only.
    ('service', 'androidx.glance.appwidget.GlanceRemoteViewsService'): entry(
        permission='android.permission.BIND_REMOTEVIEWS'),
    ('service', 'androidx.work.impl.background.systemjob.SystemJobService'): entry(
        permission='android.permission.BIND_JOB_SERVICE'),
    ('receiver', 'androidx.work.impl.diagnostics.DiagnosticsReceiver'): entry(
        permission='android.permission.DUMP',
        filters=[intent_filter(['androidx.work.diagnostics.REQUEST_DIAGNOSTICS'])]),
    ('receiver', 'androidx.profileinstaller.ProfileInstallReceiver'): entry(
        permission='android.permission.DUMP',
        filters=[intent_filter([f'androidx.profileinstaller.action.{action}'])
                 for action in ('BENCHMARK_OPERATION', 'INSTALL_PROFILE', 'SAVE_PROFILE', 'SKIP_FILE')]),
}


# (tag, name, maxSdkVersion) of each requested permission: the app's own, then
# those of workmanager_android, androidx.work, androidx.biometric,
# flutter_local_notifications and androidx.core.
PERMISSIONS = {
    ('uses-permission', 'android.permission.INTERNET', None),
    ('uses-permission', 'android.permission.ACCESS_NETWORK_STATE', None),
    ('uses-permission', 'android.permission.POST_NOTIFICATIONS', None),
    ('uses-permission', 'android.permission.SCHEDULE_EXACT_ALARM', None),
    ('uses-permission', 'android.permission.RECEIVE_BOOT_COMPLETED', None),
    ('uses-permission', 'android.permission.USE_BIOMETRIC', None),
    ('uses-permission', 'android.permission.FOREGROUND_SERVICE', None),
    ('uses-permission', 'android.permission.FOREGROUND_SERVICE_SHORT_SERVICE', None),
    ('uses-permission', 'android.permission.WAKE_LOCK', None),
    ('uses-permission', 'android.permission.USE_FINGERPRINT', None),
    ('uses-permission', 'android.permission.VIBRATE', None),
    ('uses-permission', f'{APP}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION', None),
}
# The names of the uses-feature elements whose android:required is not "false".
FEATURES = set()


def attribute(element, name):
    return element.get(ANDROID + name)


def attributes(element):
    return {name[len(ANDROID):] if name.startswith(ANDROID) else name: value
            for name, value in element.attrib.items()}


def exported_components(application):
    found, problems = {}, []
    for element in application:
        if element.tag not in COMPONENTS:
            continue
        filters = element.findall('intent-filter')
        exported = attribute(element, 'exported')
        name = attribute(element, 'name')
        if exported not in (None, 'true', 'false'):
            problems.append(f'{element.tag} {name}: android:exported is {exported!r}, not "true" or "false"')
        if exported == 'false' or (exported is None and not filters):
            continue
        found[(element.tag, name)] = entry(attribute(element, 'permission'), [
            intent_filter([attribute(a, 'name') for a in f.findall('action')],
                          [attribute(c, 'name') for c in f.findall('category')],
                          [attributes(d) for d in f.findall('data')])
            for f in filters])
    return found, problems


def requested(manifest):
    """The manifest's permissions as in PERMISSIONS and its required features
    as in FEATURES."""
    permissions = {(element.tag, attribute(element, 'name'), attribute(element, 'maxSdkVersion'))
                   for tag in PERMISSION_TAGS for element in manifest.findall(tag)}
    features = {attribute(element, 'name') or f"glEsVersion {attribute(element, 'glEsVersion')}"
                for element in manifest.findall('uses-feature') if attribute(element, 'required') != 'false'}
    return permissions, features


def permission_order(item):
    tag, name, max_sdk = item
    return name, tag, max_sdk or ''


def describe_permission(item):
    tag, name, max_sdk = item
    return f'{tag} {name}' + (f' maxSdkVersion={max_sdk}' if max_sdk else '')


def describe(value):
    permission, filters = value
    described = ', '.join(
        f'intent_filter({list(actions)!r}, {list(categories)!r}, {[dict(d) for d in data]!r})'
        for actions, categories, data in filters)
    return f'entry(permission={permission!r}, filters=[{described}])'


def check(manifest):
    application = manifest.find('application')
    problems = []
    if attribute(application, 'allowBackup') != 'false':
        problems.append('application: android:allowBackup is not "false"')
    if attribute(application, 'dataExtractionRules') != RULES:
        problems.append(f'application: android:dataExtractionRules is not "{RULES}"')
    if attribute(application, 'networkSecurityConfig') != NETWORK_CONFIG_REFERENCE:
        problems.append(f'application: android:networkSecurityConfig is not "{NETWORK_CONFIG_REFERENCE}"')
    for element in application:
        name = attribute(element, 'name') or ''
        if element.tag in COMPONENTS and name.startswith(SENTRY_PREFIX):
            problems.append(f'a Sentry component starts with the app: {element.tag} {name}')
    for key, value in SENTRY_META_DATA.items():
        values = [attribute(e, 'value') for e in application.findall('meta-data') if attribute(e, 'name') == key]
        if values != [value]:
            problems.append(f'application: meta-data {key} is not "{value}"')
    # The SDK applies them before the app's options, so one the app does not
    # set stays, such as an attachment, which never passes beforeSend.
    for element in application.iter('meta-data'):
        name = attribute(element, 'name') or ''
        if name.startswith(SENTRY_PREFIX) and name not in SENTRY_META_DATA:
            problems.append(f'meta-data {name} sets a Sentry option; only {", ".join(SENTRY_META_DATA)} may')
    found, export_problems = exported_components(application)
    problems += export_problems
    for key in sorted(found.keys() - ALLOWED.keys()):
        problems.append(f'newly exported: {key[0]} {key[1]}\n    {describe(found[key])}')
    for key in sorted(ALLOWED.keys() - found.keys()):
        problems.append(f'no longer exported: {key[0]} {key[1]}')
    for key in sorted(found.keys() & ALLOWED.keys()):
        if found[key] != ALLOWED[key]:
            problems.append(f'changed: {key[0]} {key[1]}\n    allowed {describe(ALLOWED[key])}'
                            f'\n    found   {describe(found[key])}')
    permissions, features = requested(manifest)
    for item in sorted(permissions - PERMISSIONS, key=permission_order):
        problems.append(f'newly requested: {describe_permission(item)}')
    for item in sorted(PERMISSIONS - permissions, key=permission_order):
        problems.append(f'no longer requested: {describe_permission(item)}')
    for name in sorted(features - FEATURES):
        problems.append(f'newly required: uses-feature {name}')
    for name in sorted(FEATURES - features):
        problems.append(f'no longer required: uses-feature {name}')
    return found, problems


def check_network_config(config):
    """Problems of the network security config: one domain-config for
    SENTRY_DOMAIN and its subdomains, without cleartext, trusting the
    system's CAs only (not the user's, which the base-config trusts for
    self-hosted servers)."""
    matching = [d for d in config.findall('domain-config')
                if any((domain.text or '').strip() == SENTRY_DOMAIN and domain.get('includeSubdomains') == 'true'
                       for domain in d.findall('domain'))]
    if len(matching) != 1:
        return [f'network security config: not exactly one domain-config for {SENTRY_DOMAIN} with includeSubdomains']
    sentry, problems = matching[0], []
    if sentry.get('cleartextTrafficPermitted') != 'false':
        problems.append(f'network security config: {SENTRY_DOMAIN} allows cleartext')
    sources = [c.get('src') for anchors in sentry.findall('trust-anchors') for c in anchors.findall('certificates')]
    if sources != ['system']:
        problems.append(f'network security config: {SENTRY_DOMAIN} trusts {sources}, not the system CAs only')
    # The most specific domain wins, so no other one may name Sentry's hosts.
    others = [d for d in config.iter('domain-config') if d is not sentry]
    for other in others:
        for domain in other.findall('domain'):
            name = (domain.text or '').strip()
            if name == SENTRY_DOMAIN or name.endswith('.' + SENTRY_DOMAIN):
                problems.append(f'network security config: another domain-config names {name}')
    return problems


def manifest_from_allowed():
    manifest = ElementTree.Element('manifest')
    for tag, name, max_sdk in PERMISSIONS:
        element = ElementTree.SubElement(manifest, tag, {ANDROID + 'name': name})
        if max_sdk:
            element.set(ANDROID + 'maxSdkVersion', max_sdk)
    for name in FEATURES:
        ElementTree.SubElement(manifest, 'uses-feature', {ANDROID + 'name': name})
    application = ElementTree.SubElement(
        manifest, 'application', {ANDROID + 'allowBackup': 'false', ANDROID + 'dataExtractionRules': RULES,
                                  ANDROID + 'networkSecurityConfig': NETWORK_CONFIG_REFERENCE})
    for key, value in SENTRY_META_DATA.items():
        ElementTree.SubElement(application, 'meta-data', {ANDROID + 'name': key, ANDROID + 'value': value})
    for (tag, name), (permission, filters) in ALLOWED.items():
        component = ElementTree.SubElement(application, tag, {ANDROID + 'name': name, ANDROID + 'exported': 'true'})
        if permission:
            component.set(ANDROID + 'permission', permission)
        for actions, categories, data in filters:
            element = ElementTree.SubElement(component, 'intent-filter')
            for action in actions:
                ElementTree.SubElement(element, 'action', {ANDROID + 'name': action})
            for category in categories:
                ElementTree.SubElement(element, 'category', {ANDROID + 'name': category})
            for d in data:
                ElementTree.SubElement(element, 'data', {ANDROID + k: v for k, v in d})
    return manifest


def component(manifest, name):
    return next(e for e in manifest.find('application') if attribute(e, 'name') == name)


def add(manifest, tag, name, exported=None, actions=()):
    element = ElementTree.SubElement(manifest.find('application'), tag, {ANDROID + 'name': name})
    if exported is not None:
        element.set(ANDROID + 'exported', exported)
    if actions:
        intent = ElementTree.SubElement(element, 'intent-filter')
        for action in actions:
            ElementTree.SubElement(intent, 'action', {ANDROID + 'name': action})


def regroup_share_filters(manifest):
    first, second = component(manifest, f'{APP}.ShareTargetActivity').findall('intent-filter')
    first_data, second_data = first.findall('data'), second.findall('data')
    for d in first_data:
        first.remove(d)
        second.append(d)
    for d in second_data:
        second.remove(d)
        first.append(d)


def add_data_attribute(name):
    def mutate(manifest):
        component(manifest, f'{APP}.TaskLinkActivity').find('intent-filter/data').set(ANDROID + name, '.*')
    return mutate


def self_test():
    application = lambda m: m.find('application')
    cases = [
        ('the allowed components', lambda m: None, True),
        ('a component exported with "false" and a filter', lambda m: add(m, 'activity', 'x.Hidden', 'false', [VIEW]),
         True),
        ('a new exported receiver', lambda m: add(m, 'receiver', 'x.Leak', 'true'), False),
        ('an export through an intent filter', lambda m: add(m, 'activity', 'x.Implicit', actions=[VIEW]), False),
        ('an export through a resource', lambda m: add(m, 'receiver', 'x.Flag', '@bool/exported'), False),
        ('a component no longer exported', lambda m: application(m).remove(component(m, f'{APP}.TaskLinkActivity')),
         False),
        ('BROWSABLE added', lambda m: ElementTree.SubElement(
            component(m, f'{APP}.MainActivity').find('intent-filter'), 'category', {ANDROID + 'name': BROWSABLE}),
         False),
        ('a permission dropped', lambda m: component(m, 'androidx.work.impl.background.systemjob.SystemJobService')
         .attrib.pop(ANDROID + 'permission'), False),
        ('filters regrouped', regroup_share_filters, False),
        ('backups allowed', lambda m: application(m).set(ANDROID + 'allowBackup', 'true'), False),
        ('no extraction rules', lambda m: application(m).attrib.pop(ANDROID + 'dataExtractionRules'), False),
        ('no network security config', lambda m: application(m).attrib.pop(ANDROID + 'networkSecurityConfig'), False),
        ("Sentry's unexported init provider", lambda m: add(
            m, 'provider', 'io.sentry.android.core.SentryInitProvider', 'false'), False),
        ("Sentry's performance provider", lambda m: add(
            m, 'provider', 'io.sentry.android.core.SentryPerformanceProvider', 'false'), False),
        ('Sentry auto-init not off', lambda m: remove_meta_data(m, 'io.sentry.auto-init'), False),
        ("Sentry's network breadcrumbs not off", lambda m: remove_meta_data(m, 'io.sentry.breadcrumbs.network-events'),
         False),
        ("Sentry's network breadcrumbs on", lambda m: meta_data(m, 'io.sentry.breadcrumbs.network-events').set(
            ANDROID + 'value', 'true'), False),
        ("a library's Sentry option", lambda m: add_meta_data(application(m), 'io.sentry.anr.attach-thread-dumps',
                                                               'true'), False),
        ('a Sentry option set off', lambda m: add_meta_data(application(m), 'io.sentry.debug', 'false'), False),
        ('a Sentry option inside a component', lambda m: add_meta_data(
            component(m, f'{APP}.MainActivity'), 'io.sentry.tombstone.attach-raw', 'true'), False),
        ('Sentry auto-init twice', lambda m: add_meta_data(application(m), 'io.sentry.auto-init', 'false'), False),
        ('meta-data of another library', lambda m: add_meta_data(application(m), 'io.flutter.embedding.x', 'true'),
         True),
        ("a plugin's dataSync foreground service", lambda m: add_permission(
            m, 'android.permission.FOREGROUND_SERVICE_DATA_SYNC'), False),
        ('the advertising ID', lambda m: add_permission(m, 'com.google.android.gms.permission.AD_ID'), False),
        ('photos from API 23 on', lambda m: add_permission(
            m, 'android.permission.READ_MEDIA_IMAGES', 'uses-permission-sdk-23'), False),
        ('a pinned permission from API 23 on only', lambda m: setattr(
            requested_element(m, 'android.permission.VIBRATE'), 'tag', 'uses-permission-sdk-23'), False),
        ('VIBRATE no longer requested', lambda m: m.remove(requested_element(m, 'android.permission.VIBRATE')), False),
        ('a maxSdkVersion added', lambda m: requested_element(m, 'android.permission.WAKE_LOCK').set(
            ANDROID + 'maxSdkVersion', '32'), False),
        ('a required feature', lambda m: add_feature(m, 'android.hardware.camera'), False),
        ('a required OpenGL ES version', lambda m: ElementTree.SubElement(
            m, 'uses-feature', {ANDROID + 'glEsVersion': '0x00030000'}), False),
        ('an optional feature', lambda m: add_feature(m, 'android.hardware.camera', required='false'), True),
    ] + [(f'a data element with {name}', add_data_attribute(name), False)
         for name in ('pathSuffix', 'pathAdvancedPattern', 'ssp', 'sspPrefix', 'sspPattern', 'port')]
    failed = 0
    for description, mutate, passes in cases:
        manifest = manifest_from_allowed()
        mutate(manifest)
        _, problems = check(manifest)
        failed += report(description, passes, problems)
    config_cases = network_config_cases()
    for description, mutate, passes in config_cases:
        config = ElementTree.parse(NETWORK_CONFIG).getroot()
        mutate(config)
        failed += report(description, passes, check_network_config(config))
    if failed:
        return 1
    print(f'Self-test: {len(cases) + len(config_cases)} cases as expected.')
    return 0


def report(description, passes, problems):
    if (not problems) == passes:
        return 0
    print(f'FAILED: {description}: expected {"a pass" if passes else "a failure"}')
    for problem in problems:
        print(f'  {problem}')
    return 1


def add_permission(manifest, name, tag='uses-permission'):
    ElementTree.SubElement(manifest, tag, {ANDROID + 'name': name})


def requested_element(manifest, name):
    return next(e for tag in PERMISSION_TAGS for e in manifest.findall(tag) if attribute(e, 'name') == name)


def add_feature(manifest, name, required=None):
    element = ElementTree.SubElement(manifest, 'uses-feature', {ANDROID + 'name': name})
    if required is not None:
        element.set(ANDROID + 'required', required)


def meta_data(manifest, name):
    return next(e for e in manifest.find('application').findall('meta-data') if attribute(e, 'name') == name)


def remove_meta_data(manifest, name):
    manifest.find('application').remove(meta_data(manifest, name))


def add_meta_data(parent, name, value):
    ElementTree.SubElement(parent, 'meta-data', {ANDROID + 'name': name, ANDROID + 'value': value})


def sentry_config(config):
    return next(d for d in config.findall('domain-config')
                if any((domain.text or '').strip() == SENTRY_DOMAIN for domain in d.findall('domain')))


def add_domain_config(config, name, parent=None):
    element = ElementTree.SubElement(config if parent is None else parent, 'domain-config')
    ElementTree.SubElement(element, 'domain').text = name
    anchors = ElementTree.SubElement(element, 'trust-anchors')
    ElementTree.SubElement(anchors, 'certificates', {'src': 'user'})


def network_config_cases():
    return [
        ("the app's config", lambda c: None, True),
        ('no domain-config for Sentry', lambda c: c.remove(sentry_config(c)), False),
        ('Sentry without its subdomains', lambda c: sentry_config(c).find('domain').attrib.pop('includeSubdomains'),
         False),
        ('cleartext to Sentry', lambda c: sentry_config(c).set('cleartextTrafficPermitted', 'true'), False),
        ("Sentry trusting the user's CAs", lambda c: ElementTree.SubElement(
            sentry_config(c).find('trust-anchors'), 'certificates', {'src': 'user'}), False),
        ('Sentry without trust anchors', lambda c: sentry_config(c).remove(sentry_config(c).find('trust-anchors')),
         False),
        ('a more specific domain-config for an ingest host', lambda c: add_domain_config(c, 'o1.ingest.sentry.io'),
         False),
        ('a nested domain-config', lambda c: add_domain_config(c, 'ingest.sentry.io', sentry_config(c)), False),
        ('a domain-config for another host', lambda c: add_domain_config(c, 'tasks.example.org'), True),
    ]


def main(arguments):
    if '--self-test' in arguments:
        return self_test()
    show = '--print' in arguments
    paths = [a for a in arguments if a != '--print']
    path = paths[0] if paths else DEFAULT_MANIFEST
    if not os.path.isfile(path):
        print(f'No merged manifest at {path}; build the release APK first.')
        return 2
    manifest = ElementTree.parse(path).getroot()
    found, problems = check(manifest)
    problems += check_network_config(ElementTree.parse(NETWORK_CONFIG).getroot())
    permissions, features = requested(manifest)
    if show:
        for key in sorted(found):
            print(f'{key!r}: {describe(found[key])},')
        for item in sorted(permissions, key=permission_order):
            print(f'{item!r},')
        for name in sorted(features):
            print(f'{name!r},')
    if problems:
        print(f'{path} differs from what tool/check_exported_components.py allows:')
        for problem in problems:
            print(f'  {problem}')
        return 1
    print(f'{len(found)} exported components, {len(permissions)} permissions and {len(features)} required features '
          f'as allowed; backups off; no Sentry component, its network breadcrumbs off, no other Sentry meta-data; '
          f'{SENTRY_DOMAIN} over https with the system CAs only.')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
