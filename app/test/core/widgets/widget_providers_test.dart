import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/core/widgets/no_widget_host.dart';
import 'package:vikunja_mobile/core/widgets/plugin_widget_host.dart';
import 'package:vikunja_mobile/core/widgets/widget_config.dart';
import 'package:vikunja_mobile/core/widgets/widget_providers.dart';

// The widget extension needs iOS 17, while the app runs from iOS 15
// (decision log: Notifications and widgets).
void main() {
  test('iOS widgets need iOS 17; a version that cannot be read counts as '
      'supported', () {
    expect(widgetsSupportedOn('Version 15.0 (Build 19A346)'), isFalse);
    expect(widgetsSupportedOn('Version 16.7.10 (Build 20H350)'), isFalse);
    expect(widgetsSupportedOn('Version 17.0 (Build 21A329)'), isTrue);
    expect(widgetsSupportedOn('Version 26.1 (Build 23B85)'), isTrue);
    expect(widgetsSupportedOn(''), isTrue);
  });

  test('only iOS looks at its version', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(widgetsSupportedProvider), isTrue);
  });

  group('on iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    ProviderContainer container({required bool supported}) {
      final container = ProviderContainer(
        overrides: [widgetsSupportedProvider.overrideWithValue(supported)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('below iOS 17 no widget file is written and no list is always '
        'published', () {
      final below = container(supported: false);

      expect(below.read(widgetHostProvider), isA<NoWidgetHost>());
      expect(below.read(widgetAlwaysPublishedKindsProvider), isEmpty);
    });

    test('from iOS 17 the plugin writes the smart lists and the New task '
        'button, which the app cannot ask iOS about', () {
      final from = container(supported: true);

      expect(from.read(widgetHostProvider), isA<PluginWidgetHost>());
      expect(
        from.read(widgetAlwaysPublishedKindsProvider),
        containsAll(const [TodayKind(), OverdueKind(), QuickAddKind()]),
      );
    });
  });
}
