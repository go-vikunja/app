"""Checks .github/workflows: triggers, permissions, pins, secrets and the
scripts each job runs (decision log: Releases). Parsed with Ruby's YAML,
because Python has no YAML parser without third-party packages."""
import glob
import json
import os
import re
import shutil
import subprocess
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORKFLOWS = os.path.join(ROOT, '.github', 'workflows')
DEPENDABOT = os.path.join(ROOT, '.github', 'dependabot.yml')
EDITOR_NODE = os.path.join(ROOT, 'app', 'editor', '.nvmrc')
COMPOSE = os.path.join(ROOT, 'test_servers', 'docker-compose.yaml')
SERVER_CAPABILITIES = os.path.join(ROOT, 'packages', 'vikunja_domain', 'lib', 'src', 'server',
                                   'server_capabilities.dart')

WORKFLOW_FILES = {'ci.yaml', 'release.yaml', 'upstream.yaml', 'website.yaml', 'server-release.yaml',
                  'contract-matrix.yaml', 'crowdin.yaml', 'store-listing.yaml'}
CACHE_ACTIONS = {'actions/cache', 'actions/cache/restore', 'actions/cache/save'}
ALLOWED_ACTIONS = {*CACHE_ACTIONS, 'actions/checkout', 'actions/setup-node', 'actions/upload-artifact',
                   'actions/download-artifact'}
RUNNERS = {'ubuntu-24.04', 'xcode-27'}
CI_JOB_SCRIPTS = {
    'checks': {'tool/ci/needs_succeeded.sh'},
    'static-checks': {'tool/ci/checks.sh', 'tool/ci/outdated.sh', 'tool/ci/trim_flutter.sh'},
    'app-tests': {'tool/ci/test.sh'},
    'package-tests': {'tool/ci/test.sh'},
    'editor': {'tool/ci/editor.sh'},
    'contract': {'tool/ci/needs_succeeded.sh'},
    'contract-tests': {'tool/ci/contract.sh'},
    'android': {'tool/ci/needs_succeeded.sh'},
    'android-checks': {'tool/ci/android.sh'},
    'osv': {'tool/ci/osv.sh'},
    'ios': {'tool/ci/needs_succeeded.sh'},
    'ios-checks': {'tool/ci/ios.sh'},
}
# The checks "main protect" requires (docs/releasing.md), and the jobs each
# gathers: a job of ci.yaml not named here is no required check.
REQUIRED_CHECKS = {'checks': {'static-checks', 'app-tests', 'package-tests'}, 'editor': set(), 'contract': {'contract-tests'},
                   'android': {'android-checks'}, 'osv': set(), 'ios': {'ios-checks'}}
GATE_RUN = 'tool/ci/needs_succeeded.sh'
RELEASE_JOBS = ('build', 'build-ios', 'secret-scope', 'publish', 'publish-ios', 'dry-run', 'dry-run-ios')
# The sqlite3 build hook keeps its downloads
# there and takes one again only when it matches its package's SHA-256.
SQLITE_CACHE_PATH = ['.dart_tool/hooks_runner/shared/sqlite3/build/download-*',
                     '!.dart_tool/hooks_runner/shared/sqlite3/build/download-*/*.tmp']
SIGNING_SECRETS = ('KEYSTORE_BASE64', 'KEY_PROPERTIES', 'APK_KEYSTORE_BASE64', 'APK_KEY_PROPERTIES')
PLAY_SECRET = 'GOOGLE_PLAY_SERVICE_ACCOUNT_JSON'
S3_SECRETS = ('S3_ACCESS_KEY', 'S3_SECRET_KEY', 'S3_ENDPOINT', 'S3_BUCKET', 'S3_REGION')
SECRETS = SIGNING_SECRETS + (PLAY_SECRET,) + S3_SECRETS
IOS_CREDENTIALS = ('VIKUNJA_APP_IOS_CERTIFICATE_BASE64', 'VIKUNJA_APP_IOS_CERTIFICATE_PASSWORD',
                   'VIKUNJA_APP_ASC_KEY_P8')
IOS_SECRETS = IOS_CREDENTIALS + ('VIKUNJA_APP_IOS_APP_PROFILE_BASE64', 'VIKUNJA_APP_IOS_WIDGETS_PROFILE_BASE64',
                                 'VIKUNJA_APP_ASC_KEY_ID', 'VIKUNJA_APP_ASC_ISSUER_ID')
# The credentials among them, which no repository or organisation secret may
# hold: the job secret-scope sees only those.
CREDENTIALS = SIGNING_SECRETS + (PLAY_SECRET, 'S3_ACCESS_KEY', 'S3_SECRET_KEY') + IOS_CREDENTIALS
OUTSIDE_RELEASE_ENVIRONMENT = '${{ ' + ' || '.join(f"secrets.{name} != ''" for name in CREDENTIALS) + ' }}'
# Each job's token: write access only to publish a release and to push the
# Crowdin branch with its pull request.
JOB_PERMISSIONS = {'release.yaml: publish': {'contents': 'write'},
                   'crowdin.yaml: pull-request': {'contents': 'write', 'pull-requests': 'write'}}
ENVIRONMENTS = {'release.yaml: publish': 'release', 'release.yaml: publish-ios': 'release',
                'crowdin.yaml: translations': 'crowdin', 'store-listing.yaml: google-play': 'store-listing',
                'store-listing.yaml: app-store': 'store-listing'}
CROWDIN_TOKEN = {'CROWDIN_PERSONAL_TOKEN': '${{ secrets.CROWDIN_PERSONAL_TOKEN }}'}
# The Crowdin job outside the environment sees only a repository or
# organisation copy of the token.
OUTSIDE_CROWDIN_ENVIRONMENT = {'OUTSIDE_CROWDIN_ENVIRONMENT': "${{ secrets.CROWDIN_PERSONAL_TOKEN != '' }}"}
CROWDIN_ARTIFACT = 'crowdin-translations'
LISTING_SECRET = 'VIKUNJA_APP_PLAY_LISTING_SERVICE_ACCOUNT_JSON'
LISTING_UPLOAD = 'tool/ci/play_listing.sh upload'
OUTSIDE_STORE_LISTING_ENVIRONMENT = {'OUTSIDE_STORE_LISTING_ENVIRONMENT': f"${{{{ secrets.{LISTING_SECRET} != '' }}}}"}
ASC_LISTING_SECRETS = ('VIKUNJA_APP_ASC_LISTING_KEY_ID', 'VIKUNJA_APP_ASC_LISTING_ISSUER_ID',
                       'VIKUNJA_APP_ASC_LISTING_KEY_P8')
ASC_LISTING_UPLOAD = 'tool/ci/asc_listing.sh upload'
OUTSIDE_STORE_LISTING_ENVIRONMENT_ASC = {
    'OUTSIDE_STORE_LISTING_ENVIRONMENT': "${{ secrets.VIKUNJA_APP_ASC_LISTING_KEY_P8 != '' }}"}
# The secrets each workflow names; the others name none.
WORKFLOW_SECRETS = {'release.yaml': set(SECRETS + IOS_SECRETS), 'crowdin.yaml': {'CROWDIN_PERSONAL_TOKEN'},
                    'store-listing.yaml': {LISTING_SECRET, *ASC_LISTING_SECRETS}}
BANNED = ('pull_request_target', 'workflow_run', 'self-hosted', 'fetch-depth', 'ACTIONS_STEP_DEBUG',
          'ACTIONS_RUNNER_DEBUG', 'secrets: inherit')

NOT_SCHEDULED = "github.event_name != 'schedule'"
OFFICIAL = "github.repository == 'go-vikunja/app'"
OFFICIAL_MAIN = f"{OFFICIAL} && github.ref == 'refs/heads/main'"
DRY_RUN_VARIABLE = "vars.VIKUNJA_APP_RELEASE_DRY_RUN == 'true'"
UNSIGNED = {'name': 'release-unsigned', 'path': 'build/release/unsigned'}
PUBLISH_RUNS = ['tool/ci/release_publish.sh check', 'tool/ci/release_sign.sh', 'tool/ci/release_publish.sh play',
                'tool/ci/release_publish.sh dl', 'tool/ci/release_publish.sh github']
DRY_RUN_RUNS = ['tool/ci/release_publish.sh --dry-run check', 'tool/ci/release_sign.sh --dry-run',
                'tool/ci/release_publish.sh --dry-run play', 'tool/ci/release_publish.sh --dry-run dl',
                'tool/ci/release_publish.sh --dry-run github']
IOS_ARCHIVE = 'tool/ci/ios_release.sh --archive --tag "$GITHUB_REF_NAME"'
IOS_PUBLISH = 'tool/ci/ios_publish.sh --tag "$GITHUB_REF_NAME"'
IOS_PUBLISH_DRY_RUN = 'tool/ci/ios_publish.sh --dry-run --tag "$GITHUB_REF_NAME"'
IOS_ARCHIVED = {'name': 'release-ios', 'path': 'build/release/ios'}
IOS_JOB_VARIABLE = "vars.VIKUNJA_APP_IOS_JOB == 'true'"
# What the job with the iOS keys must not run: the build's code reaches them
# through Flutter, Dart's build hooks, CocoaPods or an Xcode build.
BUILD_CODE = re.compile(r'\b(?:flutter|dart|pod|swift|ruby|setup_flutter\w*|use_flutter|use_installed_flutter)\b')
# Only these xcodebuild calls: the export and Xcode's version.
XCODEBUILD = re.compile(r'\bxcodebuild\b(?:\s+(\S+))?')
XCODEBUILD_ACTIONS = {'-exportArchive', '-version'}
# What ios_publish.sh sources, directly or through lib.sh.
IOS_PUBLISH_LIBS = ('tool/ci/lib.sh', 'tool/ci/release_lib.sh', 'tool/ci/pins.sh')
FUNCTION = re.compile(r'^([\w-]+)\(\) \{$')
ANY_FUNCTION = re.compile(r'^\s*(?:function\s+([\w-]+)|([\w-]+)\s*\(\s*\))')
SOURCE = re.compile(r'^(?:source|\.)\s+(.+)$')
RELEASE_VARIABLES = {name: f'${{{{ vars.{name} }}}}' for name in
                     ('VIKUNJA_APP_ALLOW_INCOMPLETE_GERMAN', 'VIKUNJA_APP_SKIP_WEBSITE_CHECK', 'VIKUNJA_APP_SENTRY_DSN')}

LOCAL_USES = re.compile(r'uses: (\./\.github/workflows/[\w.-]+\.yaml)')
PINNED_USES = re.compile(r'uses: ([\w.-]+/[\w.-]+(?:/[\w./-]+)?)@([0-9a-f]{40}) # (v\d+\.\d+\.\d+)')
SCRIPT = re.compile(r'tool/ci/[\w.-]+\.sh')
SECRETS_REFERENCE = r'secrets\s*[.\[:]'
# One script with plain arguments: no pipes, lists or substitutions in a run.
ONE_SCRIPT = r'^tool/ci/[\w.-]+\.sh(?: (?:--?[\w-]+|[\w.-]+|"\$[A-Z_]+"))*$'


def load(path):
    if not shutil.which('ruby'):
        if os.environ.get('CI') == 'true':
            raise AssertionError('ruby is needed to parse the workflows')
        raise unittest.SkipTest('ruby is not installed')
    output = subprocess.run(
        ['ruby', '-ryaml', '-rjson', '-e', 'puts JSON.dump(YAML.safe_load(File.read(ARGV[0])))', path],
        check=True, capture_output=True, text=True).stdout
    return json.loads(output)


def triggers(workflow):
    # Psych reads YAML 1.1, where the key on is the boolean true.
    return workflow.get('on', workflow.get('true'))


def steps(job):
    return job.get('steps', [])


def runs(job):
    return [step['run'] for step in steps(job) if 'run' in step]


def action(step):
    return step.get('uses', '').split('@')[0]


def steps_using(job, name):
    return [step for step in steps(job) if action(step) == name]


def step_running(job, command):
    found = [step for step in steps(job) if step.get('run') == command]
    if len(found) != 1:
        raise AssertionError(f'{len(found)} steps run {command!r}')
    return found[0]


def kinds(job):
    return [action(step) if 'uses' in step else 'run' for step in steps(job)]


def code_lines(lines):
    return [line.strip() for line in lines if line.strip() and not line.lstrip().startswith('#')]


def lib_functions(texts):
    """The functions of sourced files: name -> the body's lines, or None for a
    definition that is not a `name() {` line closed by a `}` line, whose body
    the scan cannot read; and the lines outside functions, which run when the
    file is sourced."""
    bodies, outside = {}, []
    for text in texts:
        name = None
        for line in text.splitlines():
            if name is not None:
                if line == '}':
                    name = None
                else:
                    bodies[name].append(line)
            elif match := FUNCTION.match(line):
                name = match[1]
                bodies[name] = []
            elif match := ANY_FUNCTION.match(line):
                bodies.setdefault(match[1] or match[2], None)
            else:
                outside.append(line)
    return bodies, outside


def scanned_code(script, libs):
    """The code that runs when script runs: its own lines, the sourced files'
    lines outside functions and the bodies of the functions it calls, also
    through other functions. Returns those lines, the functions called and
    those whose body could not be read."""
    bodies, outside = lib_functions(libs)
    lines = code_lines(script.splitlines()) + code_lines(outside)
    called, unscanned, pending = set(), [], list(lines)
    while pending:
        line = pending.pop()
        for name, body in bodies.items():
            if name not in called and re.search(rf'(?<![\w-]){re.escape(name)}(?![\w-])', line):
                called.add(name)
                if body is None:
                    unscanned.append(name)
                else:
                    pending += code_lines(body)
                    lines += code_lines(body)
    return lines, called, sorted(unscanned)


def read(path):
    with open(os.path.join(ROOT, path), encoding='utf-8') as f:
        return f.read()


class ScannedCodeTest(unittest.TestCase):
    def test_called_functions_through_other_functions(self):
        lib = 'a() {\n  b\n}\nb() {\n  echo from b\n}\nc() {\n  flutter build\n}\nX=1\n'
        lines, called, unscanned = scanned_code('a\n# c\necho done\n', [lib])
        self.assertEqual(called, {'a', 'b'})
        self.assertEqual(unscanned, [])
        self.assertEqual(sorted(lines), sorted(['a', 'echo done', 'X=1', 'b', 'echo from b']))

    def test_a_function_the_scan_cannot_read_is_reported(self):
        lib = 'one() { flutter build; }\nfunction two {\n  dart run\n}\nthree () {\n  pod install\n}\n'
        for call in ('one', 'two', 'three'):
            with self.subTest(call):
                self.assertEqual(scanned_code(f'{call} x\n', [lib])[2], [call])
        self.assertEqual(scanned_code('echo one-two\n', [lib])[1], set())


class GitHubWorkflowsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = sorted(name for name in os.listdir(WORKFLOWS) if name.endswith(('.yml', '.yaml')))
        cls.workflows = {name: load(os.path.join(WORKFLOWS, name)) for name in cls.files}
        cls.texts = {}
        for name in cls.files:
            with open(os.path.join(WORKFLOWS, name), encoding='utf-8') as f:
                cls.texts[name] = f.read()
        cls.ci = cls.workflows['ci.yaml']
        cls.release = cls.workflows['release.yaml']
        cls.upstream = cls.workflows['upstream.yaml']
        cls.website = cls.workflows['website.yaml']
        cls.server = cls.workflows['server-release.yaml']
        cls.matrix = cls.workflows['contract-matrix.yaml']
        cls.crowdin = cls.workflows['crowdin.yaml']
        cls.listing = cls.workflows['store-listing.yaml']

    def all_jobs(self):
        for file, workflow in self.workflows.items():
            for name, job in workflow['jobs'].items():
                yield f'{file}: {name}', job

    def all_steps(self):
        for label, job in self.all_jobs():
            for index, step in enumerate(steps(job)):
                yield f'{label} step {index + 1}', step

    def test_the_workflow_files(self):
        self.assertEqual(set(self.files), WORKFLOW_FILES)

    def test_triggers(self):
        ci = triggers(self.ci)
        self.assertEqual(set(ci), {'push', 'pull_request', 'schedule', 'workflow_dispatch', 'workflow_call'})
        self.assertEqual(ci['push'], {'branches': ['main']})
        self.assertEqual(ci['schedule'], [{'cron': '23 5 * * 1'}])
        for event in ('pull_request', 'workflow_dispatch', 'workflow_call'):
            with self.subTest(event):
                self.assertIsNone(ci[event])
        self.assertEqual(triggers(self.release), {'push': {'tags': ['v*']}})
        for workflow in (self.upstream, self.website, self.server):
            with self.subTest(workflow['name']):
                weekly = triggers(workflow)
                self.assertEqual(set(weekly), {'schedule', 'workflow_dispatch'})
                self.assertEqual(len(weekly['schedule']), 1)
                self.assertIsNone(weekly['workflow_dispatch'])
        matrix = triggers(self.matrix)
        self.assertEqual(set(matrix), {'schedule', 'push', 'workflow_dispatch'})
        self.assertEqual(matrix['push'], {'tags': ['v*']})
        self.assertEqual(len(matrix['schedule']), 1)
        self.assertIsNone(matrix['workflow_dispatch'])
        crowdin = triggers(self.crowdin)
        self.assertEqual(set(crowdin), {'schedule', 'workflow_dispatch'})
        self.assertEqual(len(crowdin['schedule']), 1)
        self.assertIsNone(crowdin['workflow_dispatch'])
        self.assertEqual(triggers(self.listing), {'workflow_dispatch': {'inputs': {'store': {
            'description': 'The store whose listing goes up', 'type': 'choice',
            'options': ['both', 'google-play', 'app-store'], 'default': 'both'}}}})
        for file, workflow in self.workflows.items():
            with self.subTest(file):
                self.assertNotIn('pull_request_target', triggers(workflow))
                self.assertNotIn('workflow_run', triggers(workflow))

    def test_permissions(self):
        for file, workflow in self.workflows.items():
            with self.subTest(file):
                self.assertIn('permissions', workflow)
                self.assertEqual(workflow['permissions'], {})
        for label, job in self.all_jobs():
            with self.subTest(label):
                self.assertEqual(job.get('permissions'), JOB_PERMISSIONS.get(label, {'contents': 'read'}))

    def test_actions_are_pinned(self):
        pins = {}
        parsed = sorted(value['uses'] for _, value in [*self.all_jobs(), *self.all_steps()] if 'uses' in value)
        written = []
        for file, text in self.texts.items():
            for line in text.splitlines():
                line = line.strip().removeprefix('- ')
                if 'uses:' not in line:
                    continue
                with self.subTest(f'{file}: {line}'):
                    local = LOCAL_USES.fullmatch(line)
                    pinned = PINNED_USES.fullmatch(line)
                    self.assertTrue(local or pinned, line)
                    if local:
                        written.append(local.group(1))
                        self.assertTrue(os.path.isfile(os.path.join(ROOT, local.group(1))), line)
                    else:
                        name, sha, version = pinned.groups()
                        written.append(f'{name}@{sha}')
                        self.assertIn(name, ALLOWED_ACTIONS)
                        self.assertEqual(name.split('/')[0], 'actions')
                        pins.setdefault('/'.join(name.split('/')[:2]), set()).add((sha, version))
        self.assertEqual(sorted(written), parsed)
        for name, versions in pins.items():
            with self.subTest(name):
                self.assertEqual(len(versions), 1, versions)

    def test_checkout_keeps_no_credentials(self):
        for label, job in self.all_jobs():
            if 'uses' not in job:
                with self.subTest(f'{label} starts with a checkout'):
                    self.assertEqual(kinds(job)[0], 'actions/checkout')
        for label, step in self.all_steps():
            if action(step) == 'actions/checkout':
                with self.subTest(label):
                    # Nothing else: a repository or ref of the checkout's own choosing would run code the job's
                    # secrets meet.
                    self.assertEqual(step.get('with'), {'persist-credentials': False})

    def test_no_expressions_in_run(self):
        for label, step in self.all_steps():
            if 'run' in step:
                with self.subTest(label):
                    self.assertNotIn('${{', step['run'])

    def test_runners_and_timeouts(self):
        for label, job in self.all_jobs():
            if 'uses' in job:
                continue
            with self.subTest(label):
                self.assertIn(job.get('runs-on'), RUNNERS)
                self.assertIs(type(job.get('timeout-minutes')), int)
                self.assertGreater(job['timeout-minutes'], 0)

    def test_defaults(self):
        for file, workflow in self.workflows.items():
            with self.subTest(file):
                self.assertEqual(workflow.get('defaults', {}).get('run', {}).get('shell'), 'bash')

    def test_concurrency(self):
        concurrency = self.ci['concurrency']
        self.assertTrue(concurrency['group'].startswith('ci-'))
        self.assertIn('github.event.pull_request.number || github.ref', concurrency['group'])
        self.assertNotIn('github.workflow', concurrency['group'])
        self.assertIs(concurrency['cancel-in-progress'], True)
        self.assertNotIn('concurrency', self.release)
        self.assertEqual(self.release['jobs']['publish']['concurrency'],
                         {'group': 'release-publish', 'cancel-in-progress': False, 'queue': 'max'})
        self.assertEqual(self.release['jobs']['publish-ios']['concurrency'],
                         {'group': 'release-publish-ios', 'cancel-in-progress': False, 'queue': 'max'})
        self.assertEqual(self.crowdin['concurrency'], {'group': 'crowdin', 'cancel-in-progress': False})
        # A commit of the listing or of a release invalidates the other's open
        # edit on Google Play.
        self.assertNotIn('concurrency', self.listing)
        self.assertNotIn('concurrency', self.listing['jobs']['secret-scope'])
        self.assertEqual(self.listing['jobs']['google-play']['concurrency'],
                         self.release['jobs']['publish']['concurrency'])
        self.assertEqual(self.listing['jobs']['app-store']['concurrency'],
                         {'group': 'app-store-listing', 'cancel-in-progress': False})

    def test_the_schedule_runs_osv_only(self):
        for name, job in self.ci['jobs'].items():
            with self.subTest(name):
                if name == 'osv':
                    self.assertNotIn('if', job)
                elif name in ('ios', 'ios-checks'):
                    prefix = 'always() && ' if name == 'ios' else ''
                    self.assertEqual(job['if'], f"{prefix}{NOT_SCHEDULED} && ({OFFICIAL} || {IOS_JOB_VARIABLE})")
                elif REQUIRED_CHECKS.get(name):
                    self.assertEqual(job['if'], f'always() && {NOT_SCHEDULED}')
                else:
                    self.assertEqual(job['if'], NOT_SCHEDULED)

    def test_ios_builds_with_the_xcode_of_the_releases(self):
        self.assertEqual(self.ci['jobs']['ios-checks']['runs-on'], 'xcode-27')
        for name in ('build-ios', 'publish-ios', 'dry-run-ios'):
            with self.subTest(name):
                self.assertEqual(self.release['jobs'][name]['runs-on'], 'xcode-27')

    def test_the_weekly_workflows(self):
        self.assertEqual(list(self.upstream['jobs']), ['versions'],
                         'a failing website or server check must not share a run, and its status, with the pins')
        self.assertEqual(list(self.website['jobs']), ['pages'])
        self.assertEqual(list(self.server['jobs']), ['server'])
        self.assertEqual(self.upstream['name'], 'Upstream versions')
        self.assertEqual(self.website['name'], 'Website pages')
        self.assertEqual(self.server['name'], 'Vikunja server release')
        for file, job, script in (('upstream.yaml', self.upstream['jobs']['versions'], 'tool/ci/upstream.sh'),
                                  ('website.yaml', self.website['jobs']['pages'], 'tool/ci/website_pages.sh'),
                                  ('server-release.yaml', self.server['jobs']['server'], 'tool/ci/server_release.sh')):
            with self.subTest(file):
                self.assertEqual(kinds(job), ['actions/checkout', 'run'])
                self.assertEqual(runs(job), [script])
                self.assertNotIn('env', job)
                self.assertNotIn('env', step_running(job, script))
                self.assertNotIn('if', job, 'it runs on the schedule and by hand')
                self.assertNotIn('vars.', self.texts[file],
                                 'no repository variable reaches the weekly run, VIKUNJA_APP_SKIP_WEBSITE_CHECK included')

    def test_the_contract_matrix(self):
        self.assertEqual(list(self.matrix['jobs']), ['contract'])
        job = self.matrix['jobs']['contract']
        self.assertEqual(job['if'], f"github.event_name != 'schedule' || {OFFICIAL}")
        self.assertEqual(kinds(job), ['actions/checkout'] + ['actions/cache'] * 3 + ['run'])
        self.assertEqual(runs(job), ['tool/ci/contract.sh'])
        self.assertEqual(step_running(job, 'tool/ci/contract.sh')['env'],
                         {'VIKUNJA_APP_TEST_VIKUNJA_IMAGE': '${{ matrix.image }}',
                          'VIKUNJA_APP_TEST_DATABASE_PATH': '${{ matrix.database_path }}'})
        self.assertIs(job['strategy']['fail-fast'], False)
        self.assertEqual(list(job['strategy']['matrix']), ['include'])
        with open(COMPOSE, encoding='utf-8') as f:
            compose = f.read()
        (immediate,) = re.findall(r'\$\{VIKUNJA_APP_TEST_DATABASE_PATH:-([^}]+)\}', compose)
        deferred = immediate.replace('_txlock=immediate&', '')
        self.assertNotEqual(deferred, immediate)
        releases = []
        for entry in job['strategy']['matrix']['include']:
            with self.subTest(entry):
                self.assertLessEqual({'release', 'image'}, set(entry))
                self.assertLessEqual(set(entry), {'release', 'image', 'database_path'})
                pinned = re.fullmatch(r'vikunja/vikunja:(\d+)\.(\d+)\.(\d+)@sha256:[0-9a-f]{64}', entry['image'])
                self.assertTrue(pinned, entry['image'])
                self.assertEqual(entry['release'], '.'.join(pinned.groups()))
                releases.append(tuple(map(int, pinned.groups())))
                self.assertEqual(entry.get('database_path', deferred), deferred)
        self.assertEqual(releases, sorted(set(releases)))
        # One release of every minor line from the floor up.
        for previous, release in zip(releases, releases[1:]):
            if release[0] == previous[0]:
                self.assertEqual(release[1], previous[1] + 1, f'{previous} -> {release}')
        with open(SERVER_CAPABILITIES, encoding='utf-8') as f:
            floor = re.search(r'minimumSupportedVersion = ServerVersion\((\d+), (\d+), (\d+)\)', f.read())
        self.assertEqual(releases[0], tuple(map(int, floor.groups())))
        defaults = set(re.findall(r'\$\{VIKUNJA_APP_TEST_VIKUNJA_IMAGE:-([^}]+)\}', compose))
        self.assertEqual(len(defaults), 1)
        self.assertEqual(job['strategy']['matrix']['include'][-1]['image'], defaults.pop())

    def test_dependabot_updates_the_actions(self):
        config = load(DEPENDABOT)
        self.assertEqual(config['version'], 2)
        (update,) = config['updates']
        self.assertEqual(update['package-ecosystem'], 'github-actions')
        self.assertEqual(update['directory'], '/')
        self.assertEqual(update['schedule']['interval'], 'weekly')
        self.assertGreaterEqual(update['cooldown']['default-days'], 1)

    def test_the_ci_jobs_and_their_scripts(self):
        self.assertEqual(set(self.ci['jobs']), set(CI_JOB_SCRIPTS))
        for name, expected in sorted(CI_JOB_SCRIPTS.items()):
            with self.subTest(name):
                self.assertNotIn('name', self.ci['jobs'][name])
                scripts = {script for line in runs(self.ci['jobs'][name]) for script in SCRIPT.findall(line)}
                self.assertEqual(scripts, expected)
        self.assertLessEqual(set(RELEASE_JOBS), set(self.release['jobs']))

    def test_the_required_checks_gather_every_other_job(self):
        jobs = self.ci['jobs']
        gathered = set().union(*REQUIRED_CHECKS.values())
        self.assertEqual(set(jobs), set(REQUIRED_CHECKS) | gathered)
        for name, parts in REQUIRED_CHECKS.items():
            if not parts:
                continue
            with self.subTest(name):
                gate = jobs[name]
                self.assertEqual(set(gate['needs']), parts)
                self.assertEqual(kinds(gate), ['actions/checkout', 'run'])
                self.assertEqual(runs(gate), [GATE_RUN])
                self.assertEqual(step_running(gate, GATE_RUN)['env'], {'NEEDS': '${{ toJSON(needs) }}'})
                for part in parts:
                    self.assertNotIn('needs', jobs[part])
        self.assertEqual(set(REQUIRED_CHECKS) & gathered, set())

    def test_every_native_build_and_test_runs(self):
        for platform in ('ios', 'android'):
            job = self.ci['jobs'][platform + '-checks']
            self.assertEqual(job['strategy'], {'fail-fast': False, 'matrix': {'part': ['build', 'test']}})
            step = step_running(job, f'tool/ci/{platform}.sh "$PART"')
            self.assertNotIn('if', step)
            self.assertEqual(step['env'], {'PART': '${{ matrix.part }}'})

    def test_gradle_task_cache_is_only_for_apk_builds(self):
        caches = steps_using(self.ci['jobs']['android-checks'], 'actions/cache')
        (tasks,) = [step for step in caches if step['with']['path'] == '.cache/gradle/apk-tasks']
        self.assertEqual(tasks['if'], "matrix.part == 'build'")

    def test_flutter_intermediates_are_scoped_to_native_builds(self):
        for platform in ('android', 'ios'):
            job = self.ci['jobs'][platform + '-checks']
            (cache,) = [s for s in steps_using(job, 'actions/cache')
                        if s['with']['path'] == 'app/.dart_tool/flutter_build']
            self.assertEqual(cache['if'], "matrix.part == 'build'")
            prefix = cache['with']['restore-keys']
            self.assertTrue(prefix.startswith(f'flutter-build-{platform}-'))
            for path in ('tool/ci/pins.sh', 'pubspec.lock', 'app/pubspec.yaml'):
                self.assertIn(path, prefix)
            self.assertEqual(cache['with']['key'], prefix +
                             "${{ hashFiles('app/lib/**', 'packages/*/lib/**', 'plugins/*/lib/**') }}")

    def test_ios_caches_match_the_toolchain_and_target(self):
        job = self.ci['jobs']['ios-checks']
        version = step_running(job, 'tool/ci/ios.sh cache-key')
        self.assertEqual(version['id'], 'xcode')
        caches = {s['with']['path']: s for s in steps_using(job, 'actions/cache')}
        compiler = caches['.cache/xcode']
        packages = caches['app/build/ios/SourcePackages']
        for step in (compiler, packages):
            self.assertLess(steps(job).index(version), steps(job).index(step))
            self.assertIn('${{ steps.xcode.outputs.build }}', step['with']['key'])
            self.assertNotIn('restore-keys', step['with'])
        self.assertIn('${{ matrix.part }}', compiler['with']['key'])
        self.assertEqual(packages['with']['key'].count('Package.resolved'), 2)

    def test_every_contract_shard_runs(self):
        job = self.ci['jobs']['contract-tests']
        shards = job['strategy']['matrix']['shard']
        self.assertIs(job['strategy']['fail-fast'], False)
        self.assertGreater(len(shards), 1)
        self.assertEqual(shards, list(range(1, len(shards) + 1)))
        step = step_running(job, 'tool/ci/contract.sh "$SHARD" "$SHARDS"')
        self.assertNotIn('if', step)
        self.assertEqual(step['env'], {'SHARD': '${{ matrix.shard }}', 'SHARDS': '${{ strategy.job-total }}'})

    def test_the_app_tests_run_every_shard(self):
        job = self.ci['jobs']['app-tests']
        self.assertIs(job['strategy']['fail-fast'], False)
        self.assertEqual(list(job['strategy']['matrix']), ['shard'])
        shards = job['strategy']['matrix']['shard']
        self.assertGreater(len(shards), 1)
        self.assertEqual(shards, list(range(1, len(shards) + 1)))
        run = 'tool/ci/test.sh app "$APP_SHARD" "$APP_SHARDS" 12'
        self.assertEqual(runs(job), [run])
        self.assertEqual(step_running(job, run)['env'],
                         {'APP_SHARD': '${{ matrix.shard }}', 'APP_SHARDS': '${{ strategy.job-total }}'})
        for name, parts, command in [
            ('package-tests', ['libraries', 'plugins'], 'tool/ci/test.sh packages "$PART"'),
            ('static-checks', ['generate', 'analyze', 'tools', 'release-tools'], 'tool/ci/checks.sh "$PART"'),
        ]:
            job = self.ci['jobs'][name]
            self.assertEqual(job['strategy'], {'fail-fast': False, 'matrix': {'part': parts}})
            self.assertEqual(step_running(job, command)['env'], {'PART': '${{ matrix.part }}'})

    def test_the_scripts_exist_and_are_executable(self):
        named = set()
        for label, step in self.all_steps():
            if 'run' not in step:
                continue
            with self.subTest(label):
                self.assertNotIn('\n', step['run'].strip())
                self.assertRegex(step['run'], ONE_SCRIPT)
            named.update(re.findall(r'tool/ci/[\w./-]+', step['run']))
        for path in sorted(named):
            with self.subTest(path):
                self.assertTrue(os.path.isfile(os.path.join(ROOT, path)), f'{path} is missing')
                self.assertTrue(os.access(os.path.join(ROOT, path), os.X_OK), f'{path} is not executable')

    def test_caches(self):
        for label, step in self.all_steps():
            if action(step) not in CACHE_ACTIONS:
                continue
            with self.subTest(label):
                for arguments in re.findall(r'hashFiles\(([^)]*)\)', step['with']['key']):
                    files = re.findall(r"'([^']*)'", arguments)
                    self.assertTrue(files)
                    for path in files:
                        self.assertTrue(any(os.path.isfile(p) for p in glob.iglob(os.path.join(ROOT, path),
                                                                                 recursive=True)), path)
                paths = [path.strip() for path in step['with']['path'].split('\n') if path.strip()]
                if paths == ['app/.dart_tool/build/entrypoint']:
                    self.assertTrue(label.startswith('ci.yaml: static-checks step '))
                    self.assertEqual(step['if'], "matrix.part == 'generate'")
                    self.assertNotIn('restore-keys', step['with'])
                    continue
                if paths == SQLITE_CACHE_PATH:
                    continue
                if paths == ['app/.dart_tool/flutter_build']:
                    self.assertRegex(label, r'^ci.yaml: (android|ios)-checks step ')
                    continue
                if paths == ['app/build/ios/SourcePackages']:
                    self.assertTrue(label.startswith('ci.yaml: ios-checks step '))
                    continue
                for path in paths:
                    self.assertTrue(path.startswith('.cache/'), path)
                    self.assertNotIn('..', path)
        for label, job in [*((name, self.release['jobs'][name]) for name in RELEASE_JOBS),
                           *self.crowdin['jobs'].items(), *self.listing['jobs'].items()]:
            with self.subTest(label):
                self.assertFalse(CACHE_ACTIONS.intersection(kinds(job)))
                for step in steps(job):
                    if action(step).startswith('actions/setup-'):
                        self.assertNotIn('cache', step.get('with', {}))
                self.assertNotIn('restore-keys', json.dumps(job))

    def test_linux_tests_share_one_trimmed_sdk(self):
        jobs = self.ci['jobs']
        static = jobs['static-checks']
        (save,) = steps_using(static, 'actions/cache/save')
        trim = step_running(static, 'tool/ci/trim_flutter.sh')
        self.assertEqual(trim['if'], "matrix.part == 'generate' && steps.flutter.outputs.cache-hit != 'true'")
        self.assertEqual(save['if'], trim['if'])
        self.assertLess(steps(static).index(trim), steps(static).index(save))
        self.assertEqual(save['with'], {'path': '.cache/flutter', 'key': '${{ steps.flutter.outputs.cache-primary-key }}'})
        full = steps_using(jobs['android-checks'], 'actions/cache')[0]['with']
        for name in ('static-checks', 'app-tests', 'package-tests', 'contract-tests'):
            (restore,) = steps_using(jobs[name], 'actions/cache/restore')
            self.assertEqual(restore['id'], 'flutter')
            self.assertEqual(restore['with'], {'path': full['path'], 'key': 'test-' + full['key'],
                                               'restore-keys': full['key']})

    def test_the_sqlite_cache(self):
        def sqlite_caches(job):
            return [step for step in steps_using(job, 'actions/cache')
                    if [path.strip() for path in step['with']['path'].split('\n') if path.strip()]
                    == SQLITE_CACHE_PATH]

        building = {'ci.yaml: static-checks': self.ci['jobs']['static-checks'],
                    'ci.yaml: app-tests': self.ci['jobs']['app-tests'],
                    'ci.yaml: package-tests': self.ci['jobs']['package-tests'],
                    'ci.yaml: contract-tests': self.ci['jobs']['contract-tests'], 'ci.yaml: android-checks': self.ci['jobs']['android-checks'],
                    'contract-matrix.yaml: contract': self.matrix['jobs']['contract']}
        for label, job in building.items():
            with self.subTest(label):
                (step,) = sqlite_caches(job)
                self.assertEqual(step['with']['key'],
                                 "sqlite3-${{ runner.os }}-${{ runner.arch }}-${{ github.job }}-${{ hashFiles('pubspec.lock') }}")
                self.assertEqual(step['with']['restore-keys'], 'sqlite3-${{ runner.os }}-${{ runner.arch }}-${{ github.job }}-')
                self.assertLess(steps(job).index(step), kinds(job).index('run'), 'restored before the first script')
        # iOS links the system's SQLite, and a release builds without caches.
        others = [('ci.yaml: ios-checks', self.ci['jobs']['ios-checks']),
                  *((f'release.yaml: {name}', self.release['jobs'][name]) for name in RELEASE_JOBS)]
        for label, job in others:
            with self.subTest(label):
                self.assertEqual(sqlite_caches(job), [])

    def test_node_matches_the_editor(self):
        with open(EDITOR_NODE, encoding='utf-8') as f:
            pinned = f.read().strip()
        self.assertRegex(pinned, r'^\d+(?:\.\d+){0,2}$')
        setup = steps_using(self.ci['jobs']['editor'], 'actions/setup-node')
        self.assertEqual(len(setup), 1)
        version = setup[0]['with']['node-version']
        self.assertRegex(version, r'^\d+\.\d+\.\d+$')
        self.assertTrue(f'{version}.'.startswith(f'{pinned}.'), f'{version} is not Node {pinned}')

    def test_caches_stay_in_the_workspace(self):
        expected = {'PUB_CACHE': '${{ github.workspace }}/.cache/pub',
                    'GRADLE_USER_HOME': '${{ github.workspace }}/.cache/gradle'}
        for label, env in (('ci.yaml', self.ci['env']), ('release.yaml: build', self.release['jobs']['build']['env'])):
            with self.subTest(label):
                self.assertEqual({key: env.get(key) for key in expected}, expected)

    def test_the_release_jobs(self):
        jobs = self.release['jobs']
        self.assertEqual(set(jobs), {'ci', *RELEASE_JOBS})
        self.assertEqual(jobs['ci'], {'uses': './.github/workflows/ci.yaml', 'permissions': {'contents': 'read'}})

        build = jobs['build']
        self.assertEqual(build['if'], f'{OFFICIAL} || {DRY_RUN_VARIABLE}')
        self.assertNotIn('needs', build)
        self.assertNotIn('environment', build)
        self.assertEqual(runs(build), ['tool/ci/release_build.sh --tag "$GITHUB_REF_NAME"'])
        self.assertEqual(step_running(build, 'tool/ci/release_build.sh --tag "$GITHUB_REF_NAME"')['env'],
                         RELEASE_VARIABLES)
        self.assertEqual(kinds(build), ['actions/checkout', 'run', 'actions/upload-artifact'])
        self.assertEqual(steps_using(build, 'actions/upload-artifact')[0]['with'],
                         {'name': 'release-unsigned', 'path': 'build/release/unsigned/', 'if-no-files-found': 'error',
                          'retention-days': 14})

        scope = jobs['secret-scope']
        self.assertEqual(scope['if'], OFFICIAL)
        self.assertNotIn('needs', scope)
        self.assertEqual(runs(scope), ['tool/ci/release_publish.sh scope'])
        self.assertEqual(kinds(scope), ['actions/checkout', 'run'])

        publish = jobs['publish']
        self.assertEqual(publish['if'], OFFICIAL)
        self.assertEqual(set(publish['needs']), {'ci', 'build', 'secret-scope'})
        self.assertEqual(publish['environment'], 'release')
        self.assertEqual(runs(publish), PUBLISH_RUNS)

        dry_run = jobs['dry-run']
        self.assertEqual(dry_run['if'], f"github.repository != 'go-vikunja/app' && {DRY_RUN_VARIABLE}")
        self.assertEqual(set(dry_run['needs']), {'ci', 'build'})
        self.assertNotIn('environment', dry_run)
        self.assertEqual(runs(dry_run), DRY_RUN_RUNS)

        for name, job in (('publish', publish), ('dry-run', dry_run)):
            with self.subTest(name):
                self.assertEqual(kinds(job), ['actions/checkout', 'actions/download-artifact'] + ['run'] * 5)
                self.assertEqual(steps_using(job, 'actions/download-artifact')[0]['with'], UNSIGNED)

        build_ios = jobs['build-ios']
        self.assertEqual(' '.join(build_ios['if'].split()), f'{OFFICIAL} || ({DRY_RUN_VARIABLE} && {IOS_JOB_VARIABLE})')
        self.assertNotIn('needs', build_ios)
        self.assertNotIn('environment', build_ios)
        self.assertEqual(runs(build_ios), [IOS_ARCHIVE])
        self.assertEqual(step_running(build_ios, IOS_ARCHIVE)['env'], RELEASE_VARIABLES)
        self.assertEqual(kinds(build_ios), ['actions/checkout', 'run', 'actions/upload-artifact'])
        self.assertEqual(steps_using(build_ios, 'actions/upload-artifact')[0]['with'],
                         {'name': 'release-ios', 'path': 'build/release/ios/', 'if-no-files-found': 'error',
                          'retention-days': 14})

        # Apart from publish and build: one store's failure does not hold the other.
        publish_ios = jobs['publish-ios']
        self.assertEqual(publish_ios['if'], OFFICIAL)
        self.assertEqual(set(publish_ios['needs']), {'ci', 'build-ios', 'secret-scope'})
        self.assertEqual(publish_ios['environment'], 'release')
        self.assertEqual(runs(publish_ios), [IOS_PUBLISH])

        dry_run_ios = jobs['dry-run-ios']
        self.assertEqual(' '.join(dry_run_ios['if'].split()),
                         f"github.repository != 'go-vikunja/app' && {DRY_RUN_VARIABLE} && {IOS_JOB_VARIABLE}")
        self.assertEqual(set(dry_run_ios['needs']), {'ci', 'build-ios'})
        self.assertNotIn('environment', dry_run_ios)
        self.assertEqual(runs(dry_run_ios), [IOS_PUBLISH_DRY_RUN])
        self.assertNotIn('env', step_running(dry_run_ios, IOS_PUBLISH_DRY_RUN))

        for name, job in (('publish-ios', publish_ios), ('dry-run-ios', dry_run_ios)):
            with self.subTest(name):
                self.assertEqual(kinds(job), ['actions/checkout', 'actions/download-artifact', 'run'])
                self.assertEqual(steps_using(job, 'actions/download-artifact')[0]['with'], IOS_ARCHIVED)
        for label, job in self.all_jobs():
            with self.subTest(label):
                self.assertEqual(job.get('environment'), ENVIRONMENTS.get(label))

    def test_secrets_only_in_the_publish_jobs(self):
        self.assertNotRegex(self.texts['ci.yaml'], SECRETS_REFERENCE)
        self.assertNotRegex(self.texts['upstream.yaml'], SECRETS_REFERENCE)
        self.assertNotRegex(self.texts['website.yaml'], SECRETS_REFERENCE)
        self.assertNotRegex(self.texts['server-release.yaml'], SECRETS_REFERENCE)
        self.assertNotRegex(self.texts['contract-matrix.yaml'], SECRETS_REFERENCE)
        self.assertNotRegex(json.dumps(self.crowdin['jobs']['pull-request']), SECRETS_REFERENCE)
        others = dict(self.release, jobs={name: job for name, job in self.release['jobs'].items()
                                          if name not in ('publish', 'publish-ios', 'secret-scope')})
        self.assertNotRegex(json.dumps(others), SECRETS_REFERENCE)
        for label, job in self.all_jobs():
            with self.subTest(label):
                self.assertNotIn('secrets', job)

        scope = self.release['jobs']['secret-scope']
        self.assertNotIn('env', scope)
        self.assertNotIn('environment', scope)
        check = step_running(scope, 'tool/ci/release_publish.sh scope')
        self.assertEqual(check['env'], {'OUTSIDE_RELEASE_ENVIRONMENT': OUTSIDE_RELEASE_ENVIRONMENT})
        without = dict(scope, steps=[dict(step, env={}) if step is check else step for step in steps(scope)])
        self.assertNotRegex(json.dumps(without), SECRETS_REFERENCE)

        publish = self.release['jobs']['publish']
        self.assertNotIn('env', publish)
        self.assertEqual(step_running(publish, 'tool/ci/release_publish.sh check')['env'],
                         {f'HAS_{name}': f"${{{{ secrets.{name} != '' }}}}" for name in SECRETS})
        self.assertEqual(step_running(publish, 'tool/ci/release_sign.sh')['env'],
                         {name: f'${{{{ secrets.{name} }}}}' for name in SIGNING_SECRETS})
        self.assertEqual(step_running(publish, 'tool/ci/release_publish.sh play')['env'],
                         {PLAY_SECRET: f'${{{{ secrets.{PLAY_SECRET} }}}}',
                          'VIKUNJA_APP_PLAY_ROLLOUT': '${{ vars.VIKUNJA_APP_PLAY_ROLLOUT }}',
                          'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW':
                              '${{ vars.VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW }}'})
        self.assertEqual(step_running(publish, 'tool/ci/release_publish.sh dl')['env'],
                         {name: f'${{{{ secrets.{name} }}}}' for name in S3_SECRETS})
        self.assertEqual(step_running(publish, 'tool/ci/release_publish.sh github')['env'],
                         {'GH_TOKEN': '${{ github.token }}'})
        for step in steps(publish):
            if 'uses' in step:
                self.assertNotRegex(json.dumps(step), SECRETS_REFERENCE)

        self.assertNotIn('secrets[', json.dumps(publish))
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', json.dumps(publish))), set(SECRETS))
        for name in SECRETS:
            with self.subTest(name):
                value = f'${{{{ secrets.{name} }}}}'
                self.assertEqual(sum(value in json.dumps(step) for step in steps(publish)), 1)

        # ios_publish.sh takes the secrets out of the environment before any
        # other process starts.
        publish_ios = self.release['jobs']['publish-ios']
        self.assertNotIn('env', publish_ios)
        self.assertEqual(step_running(publish_ios, IOS_PUBLISH)['env'],
                         {name: f'${{{{ secrets.{name} }}}}' for name in IOS_SECRETS})
        for step in steps(publish_ios):
            if 'uses' in step:
                self.assertNotRegex(json.dumps(step), SECRETS_REFERENCE)
        self.assertNotIn('secrets[', json.dumps(publish_ios))
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', json.dumps(publish_ios))), set(IOS_SECRETS))

    def test_which_workflows_name_which_secrets(self):
        for file, text in self.texts.items():
            with self.subTest(file):
                self.assertNotIn('secrets[', text)
                self.assertEqual(set(re.findall(r'secrets\.(\w+)', text)), WORKFLOW_SECRETS.get(file, set()))
                for expression in re.findall(r'\$\{\{(.*?)\}\}', text, re.DOTALL):
                    # toJSON(secrets) would hand over every secret without naming one.
                    self.assertNotRegex(expression, r'\bsecrets\b(?!\.\w)')

    def ios_publish_code(self):
        with open(os.path.join(ROOT, 'tool/ci/ios_publish.sh'), encoding='utf-8') as f:
            return [line.strip() for line in f.read().splitlines() if not line.lstrip().startswith('#')]

    def test_the_ios_keys_meet_no_build_code(self):
        lines, called, unscanned = scanned_code(read('tool/ci/ios_publish.sh'),
                                                [read(path) for path in IOS_PUBLISH_LIBS])
        self.assertEqual(unscanned, [], 'ios_publish.sh calls these functions, whose bodies are not scanned')
        self.assertLessEqual({'use_selected_xcode', 'sha256_of', 'check_ios_ipa_signed', 'check_remote_tag',
                              'check_ios_archived_entitlements'}, called)
        for line in lines:
            with self.subTest(line):
                self.assertNotRegex(line, BUILD_CODE)
                for match in XCODEBUILD.finditer(line):
                    self.assertIn(match[1], XCODEBUILD_ACTIONS)
                if source := SOURCE.match(line):
                    self.assertTrue(any(source[1].endswith(f'/{os.path.basename(path)}"')
                                        for path in IOS_PUBLISH_LIBS), f'{source[1]} is not scanned')

    def test_the_ios_upload_asks_github_whether_the_tag_moved(self):
        # actions/checkout makes the local tag HEAD, so only GitHub shows a
        # tag moved since build-ios.
        code = self.ios_publish_code()
        check = 'check_remote_tag "$tag" "$head_commit" "$work"'
        checks = [index for index, line in enumerate(code) if line == check]
        self.assertEqual(len(checks), 2)
        export = next(index for index, line in enumerate(code) if line.startswith('xcodebuild -exportArchive '))
        signed = code.index('check_ios_ipa_signed "$ipa" "$team" "$work" "$committed_certificate"')
        upload = next(index for index, line in enumerate(code) if line.startswith('xcrun altool --upload-package '))
        self.assertLess(checks[0], code.index('install_signing'))
        self.assertLess(code.index('install_signing'), export)
        self.assertLess(signed, checks[1])
        between = [line for line in code[checks[1] + 1:upload] if line]
        self.assertTrue(all('key' in line for line in between), between)
        self.assertLess(code.index('if ((dry_run)); then'), checks[0])

    def test_the_ios_archive_cannot_plant_a_link_to_a_key_file(self):
        # ditto writes by the local headers, which the check of the central
        # directory never sees, and the key files lie in the work folder.
        code = self.ios_publish_code()
        self.assertEqual([line for line in code if 'ditto' in line], [])
        self.assertIn('unpacked="${work}/unpacked"', code)
        self.assertIn('python3 -I tool/ci/ios_signing.py unpack "$zip" "$unpacked"', code)
        self.assertEqual([line for line in code if '>"$key_file"' in line],
                         ['(set -o noclobber && umask 077 && printf \'%s\\n\' "$key_p8" >"$key_file")'])

    def test_the_crowdin_jobs(self):
        jobs = self.crowdin['jobs']
        self.assertEqual(list(jobs), ['secret-scope', 'translations', 'pull-request'])

        scope = jobs['secret-scope']
        self.assertEqual(scope['if'], OFFICIAL_MAIN)
        self.assertNotIn('needs', scope)
        self.assertNotIn('environment', scope)
        self.assertEqual(kinds(scope), ['actions/checkout', 'run'])
        self.assertEqual(runs(scope), ['tool/ci/crowdin_sync.sh scope'])

        translations = jobs['translations']
        self.assertEqual(translations['if'], OFFICIAL_MAIN)
        self.assertEqual(translations['needs'], 'secret-scope')
        self.assertEqual(kinds(translations), ['actions/checkout', 'run', 'run', 'actions/upload-artifact'])
        self.assertEqual(runs(translations), ['tool/ci/crowdin_sync.sh upload', 'tool/ci/crowdin_sync.sh download'])
        download = step_running(translations, 'tool/ci/crowdin_sync.sh download')
        self.assertEqual(download['id'], 'download')
        self.assertEqual(translations['outputs'], {'changed': '${{ steps.download.outputs.changed }}'})
        (upload,) = steps_using(translations, 'actions/upload-artifact')
        self.assertEqual(upload['if'], "steps.download.outputs.changed == 'true'")
        self.assertEqual(upload['with'], {'name': CROWDIN_ARTIFACT, 'path': 'build/crowdin/',
                                          'if-no-files-found': 'error', 'retention-days': 1})

        pull_request = jobs['pull-request']
        self.assertEqual(pull_request['needs'], 'translations')
        self.assertEqual(' '.join(pull_request['if'].split()),
                         f"{OFFICIAL_MAIN} && needs.translations.outputs.changed == 'true'")
        self.assertEqual(kinds(pull_request), ['actions/checkout', 'actions/download-artifact', 'run'])
        self.assertEqual(runs(pull_request), ['tool/ci/crowdin_sync.sh pull-request'])
        self.assertEqual(steps_using(pull_request, 'actions/download-artifact')[0]['with'],
                         {'name': CROWDIN_ARTIFACT, 'path': 'build/crowdin'})

    def test_the_crowdin_token_only_where_the_cli_runs(self):
        translations = self.crowdin['jobs']['translations']
        self.assertNotIn('env', self.crowdin)
        for label, job in self.crowdin['jobs'].items():
            with self.subTest(label):
                self.assertNotIn('env', job)
        for command in ('tool/ci/crowdin_sync.sh upload', 'tool/ci/crowdin_sync.sh download'):
            with self.subTest(command):
                self.assertEqual(step_running(translations, command)['env'], CROWDIN_TOKEN)
        for step in steps(translations):
            if 'uses' in step:
                self.assertNotRegex(json.dumps(step), SECRETS_REFERENCE)
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', self.texts['crowdin.yaml'])), {'CROWDIN_PERSONAL_TOKEN'})
        self.assertNotIn('github.token', json.dumps(translations))
        scope = self.crowdin['jobs']['secret-scope']
        check = step_running(scope, 'tool/ci/crowdin_sync.sh scope')
        self.assertEqual(check['env'], OUTSIDE_CROWDIN_ENVIRONMENT)
        without = dict(scope, steps=[dict(step, env={}) if step is check else step for step in steps(scope)])
        self.assertNotRegex(json.dumps(without), SECRETS_REFERENCE)
        pull_request = self.crowdin['jobs']['pull-request']
        self.assertEqual(step_running(pull_request, 'tool/ci/crowdin_sync.sh pull-request')['env'],
                         {'GH_TOKEN': '${{ github.token }}'})
        self.assertEqual(self.texts['crowdin.yaml'].count('github.token'), 1)

    def test_the_store_listing_jobs(self):
        self.assertEqual(self.listing['name'], 'Store listing')
        jobs = self.listing['jobs']
        self.assertEqual(list(jobs), ['secret-scope', 'google-play', 'app-store'])

        scope = jobs['secret-scope']
        self.assertEqual(scope['if'], OFFICIAL_MAIN)
        self.assertNotIn('needs', scope)
        self.assertNotIn('environment', scope)
        self.assertEqual(kinds(scope), ['actions/checkout', 'run', 'run'])
        self.assertEqual(runs(scope), ['tool/ci/play_listing.sh scope', 'tool/ci/asc_listing.sh scope'])

        for name, other, upload in (('google-play', 'app-store', LISTING_UPLOAD),
                                    ('app-store', 'google-play', ASC_LISTING_UPLOAD)):
            with self.subTest(name):
                listing = jobs[name]
                self.assertEqual(listing['if'], f"{OFFICIAL_MAIN} && inputs.store != '{other}'")
                self.assertEqual(listing['needs'], 'secret-scope')
                self.assertEqual(listing['environment'], 'store-listing')
                self.assertEqual(kinds(listing), ['actions/checkout', 'run'])
                self.assertEqual(runs(listing), [upload])

    def test_the_listing_key_only_where_the_listing_is_uploaded(self):
        self.assertNotIn('env', self.listing)
        for label, job in self.listing['jobs'].items():
            with self.subTest(label):
                self.assertNotIn('env', job)
        listing = self.listing['jobs']['google-play']
        self.assertEqual(step_running(listing, LISTING_UPLOAD)['env'],
                         {LISTING_SECRET: f'${{{{ secrets.{LISTING_SECRET} }}}}',
                          'VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW':
                              '${{ vars.VIKUNJA_APP_PLAY_CHANGES_NOT_SENT_FOR_REVIEW }}'})
        app_store = self.listing['jobs']['app-store']
        self.assertEqual(step_running(app_store, ASC_LISTING_UPLOAD)['env'],
                         {name: f'${{{{ secrets.{name} }}}}' for name in ASC_LISTING_SECRETS})
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', json.dumps(listing))), {LISTING_SECRET})
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', json.dumps(app_store))), set(ASC_LISTING_SECRETS))
        for step in steps(listing) + steps(app_store):
            if 'uses' in step:
                self.assertNotRegex(json.dumps(step), SECRETS_REFERENCE)
        self.assertNotIn('github.token', self.texts['store-listing.yaml'])
        scope = self.listing['jobs']['secret-scope']
        checks = [step_running(scope, f'tool/ci/{script}.sh scope') for script in ('play_listing', 'asc_listing')]
        self.assertEqual(checks[0]['env'], OUTSIDE_STORE_LISTING_ENVIRONMENT)
        self.assertEqual(checks[1]['env'], OUTSIDE_STORE_LISTING_ENVIRONMENT_ASC)
        without = dict(scope, steps=[dict(step, env={}) if any(step is check for check in checks) else step
                                     for step in steps(scope)])
        self.assertNotRegex(json.dumps(without), SECRETS_REFERENCE)

    def test_bans(self):
        for file, text in self.texts.items():
            for banned in BANNED:
                with self.subTest(f'{file}: {banned}'):
                    self.assertNotIn(banned, text)
        allowed = []
        for label, job in self.all_jobs():
            with self.subTest(label):
                self.assertNotIn('continue-on-error', job)
                # A container or a service runs an image's code beside the job's secrets; secrets: inherit hands
                # all of them to a called workflow.
                for key in ('container', 'services', 'secrets'):
                    self.assertNotIn(key, job)
            for step in steps(job):
                if 'continue-on-error' in step:
                    allowed.append((label, step))
        self.assertEqual(len(allowed), 1)
        label, step = allowed[0]
        self.assertEqual(label, 'ci.yaml: static-checks')
        self.assertEqual(step, {'if': "${{ !cancelled() && matrix.part == 'analyze' }}",
                                'continue-on-error': True, 'run': 'tool/ci/outdated.sh'})
        self.assertEqual(sum(text.count('continue-on-error') for text in self.texts.values()), 1)


if __name__ == '__main__':
    unittest.main()
