import unittest

from ios_simulator import select_iphone


class SimulatorTest(unittest.TestCase):
    def test_prefers_a_standard_phone_across_runtimes(self):
        devices = {
            'com.apple.CoreSimulator.SimRuntime.iOS-27-2-Duo': [{'name': 'iPhone Duo'}],
            'com.apple.CoreSimulator.SimRuntime.iOS-27-2': [{'name': 'iPhone Air'}, {'name': 'iPhone 17'}],
            'com.apple.CoreSimulator.SimRuntime.iOS-27-0': [{'name': 'iPhone 16'}],
        }
        self.assertEqual(select_iphone(devices, '27.2')[1]['name'], 'iPhone 17')
        self.assertEqual(select_iphone(devices, '27.1')[1]['name'], 'iPhone 16')

    def test_falls_back_to_newest_supported_iphone(self):
        devices = {
            'com.apple.CoreSimulator.SimRuntime.iOS-16-4': [{'name': 'iPhone 14'}],
            'com.apple.CoreSimulator.SimRuntime.iOS-17-2': [{'name': 'iPhone 15 Pro'}],
            'com.apple.CoreSimulator.SimRuntime.iOS-17-10': [{'name': 'iPhone 15 Pro Max'}],
        }
        self.assertEqual(select_iphone(devices, '17.10')[1]['name'], 'iPhone 15 Pro Max')

    def test_no_iphone(self):
        with self.assertRaises(SystemExit):
            select_iphone({'com.apple.CoreSimulator.SimRuntime.iOS-27-2': [{'name': 'iPad Air'}]}, '27.2')
