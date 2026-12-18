"""Select an available iPhone for RunnerTests from simctl's device list."""
import json
import re
import sys


def select_iphone(devices, sdk):
    sdk_version = tuple(map(int, sdk.split('.')[:2]))
    candidates = []
    for runtime, models in devices.items():
        match = re.search(r'\.SimRuntime\.iOS-(\d+)-(\d+)', runtime)
        if not match or int(match[1]) < 17:
            continue
        version = tuple(map(int, match.groups()))
        for device in models:
            if device['name'].startswith('iPhone'):
                # The runner includes runtimes for Xcodes newer than the selected one.
                standard = bool(re.fullmatch(r'iPhone \d+', device['name']))
                candidates.append(((version <= sdk_version, standard, version), runtime, device))
    if not candidates:
        sys.exit('error: no iPhone simulator available for iOS 17 or later')
    _, runtime, device = max(candidates, key=lambda item: item[0])
    return runtime, device


if __name__ == '__main__':
    sdk = sys.argv[1]
    runtime, device = select_iphone(json.load(sys.stdin)['devices'], sdk)
    print(f"RunnerTests on {device['name']} ({runtime}, SDK {sdk})", file=sys.stderr)
    print(device['udid'])
