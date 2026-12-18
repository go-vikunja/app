"""Select an available iPhone for RunnerTests from simctl's device list."""
import json
import re
import sys


def select_iphone(devices):
    candidates = []
    for runtime, models in devices.items():
        match = re.search(r'\.SimRuntime\.iOS-(\d+)-(\d+)', runtime)
        if not match or int(match[1]) < 17:
            continue
        version = tuple(map(int, match.groups()))
        for device in models:
            if device['name'].startswith('iPhone'):
                # The Duo has a separate runtime and stalls connecting to XCTest.
                standard = bool(re.fullmatch(r'iPhone \d+', device['name']))
                candidates.append(((standard, version), runtime, device))
    if not candidates:
        sys.exit('error: no iPhone simulator available for iOS 17 or later')
    _, runtime, device = max(candidates, key=lambda item: item[0])
    return runtime, device


if __name__ == '__main__':
    runtime, device = select_iphone(json.load(sys.stdin)['devices'])
    print(f"RunnerTests on {device['name']} ({runtime})", file=sys.stderr)
    print(device['udid'])
