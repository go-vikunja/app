import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vikunja_mobile/features/attachments/application/attachment_picker.dart';
import 'package:vikunja_mobile/features/attachments/application/channel_document_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(ChannelDocumentPicker.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late List<Object?> picked;
  late FutureOr<Object?> Function(MethodCall call) copy;

  setUp(() {
    calls = [];
    picked = [];
    copy = (call) => {'path': '/cache/picked/${calls.length}', 'size': 1};
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'pick' => picked,
        'copy' => await copy(call),
        'cancel' => null,
        _ => throw MissingPluginException(),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<({List<String> files, List<String> tooLarge, List<String> failed})>
  pick({int maxBytes = 100}) async {
    final result = await ChannelDocumentPicker().pick(
      maxBytes: maxBytes,
      imagesOnly: false,
      multiple: true,
    );
    return (
      files: [for (final file in result.files) '${file.name} ${file.path}'],
      tooLarge: result.tooLarge,
      failed: result.failed,
    );
  }

  test('asks for the kind and count of files, copies each one within the '
      'limit with that limit', () async {
    picked = [
      {
        'uri': 'content://docs/1',
        'name': 'a.pdf',
        'size': 10,
        'mime': 'application/pdf',
      },
    ];

    final result = await ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: true,
      multiple: false,
    );

    expect(calls.first.arguments, {'imagesOnly': true, 'multiple': false});
    expect(calls.last.method, 'copy');
    expect(calls.last.arguments, {'uri': 'content://docs/1', 'maxBytes': 100});
    expect(result.files.single.path, '/cache/picked/2');
    expect(result.files.single.name, 'a.pdf');
    expect(result.files.single.mimeType, 'application/pdf');
  });

  test('a file the provider says is above the limit is never copied', () async {
    picked = [
      {
        'uri': 'content://docs/1',
        'name': 'huge.mov',
        'size': 101,
        'mime': null,
      },
      {'uri': 'content://docs/2', 'name': 'b.txt', 'size': 100, 'mime': null},
    ];

    final result = await pick();

    expect(
      calls.where((call) => call.method == 'copy').map((c) => c.arguments),
      [
        {'uri': 'content://docs/2', 'maxBytes': 100},
      ],
    );
    expect(result.tooLarge, ['huge.mov']);
    expect(result.files, ['b.txt /cache/picked/2']);
  });

  test('one without a known size is too large when the capped copy says '
      'so; one that cannot be read fails alone', () async {
    picked = [
      {
        'uri': 'content://docs/1',
        'name': 'big.bin',
        'size': null,
        'mime': null,
      },
      {'uri': 'content://docs/2', 'name': 'gone.txt', 'size': 1, 'mime': null},
      {'uri': 'content://docs/3', 'name': 'ok.txt', 'size': 1, 'mime': null},
    ];
    copy = (call) => switch ((call.arguments as Map)['uri']) {
      'content://docs/1' => throw PlatformException(code: 'too_large'),
      'content://docs/2' => throw PlatformException(code: 'unreadable'),
      _ => {'path': '/cache/picked/ok', 'size': 1},
    };

    final result = await pick();

    expect(result.tooLarge, ['big.bin']);
    expect(result.failed, ['gone.txt']);
    expect(result.files, ['ok.txt /cache/picked/ok']);
  });

  test(
    'names from other apps are made safe; a cancelled pick is empty',
    () async {
      picked = [
        {
          'uri': 'content://docs/1',
          'name': '../../x\u202e.txt',
          'size': 1,
          'mime': null,
        },
      ];
      expect((await pick()).files, ['.._.._x.txt /cache/picked/2']);

      picked = [];
      calls.clear();
      final cancelled = await pick();
      expect(cancelled.files, isEmpty);
      expect(calls.map((call) => call.method), ['pick']);
    },
  );
  Map<String, Object?> file(String uri, {int size = 1}) => {
    'uri': uri,
    'name': '${uri.split('/').last}.pdf',
    'size': size,
    'mime': null,
  };

  List<String> methods() => [for (final call in calls) call.method];

  test('says once that it prepares the files before the first copy, and '
      'not for a pick of nothing or of files all above the limit', () async {
    var preparing = 0;
    Future<void> pickWithCount() => ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: false,
      multiple: true,
      onPreparing: () => preparing++,
    );
    copy = (call) {
      expect(preparing, 1);
      return {'path': '/cache/picked/${calls.length}', 'size': 1};
    };
    picked = [file('content://docs/1'), file('content://docs/2')];

    await pickWithCount();
    expect(preparing, 1);

    picked = [];
    await pickWithCount();
    picked = [file('content://docs/3', size: 101)];
    await pickWithCount();
    expect(preparing, 1);
  });

  test('a cancel during a copy stops the pick: no further copy, the copies '
      'made and the one still arriving go, and nothing is picked', () async {
    final folder = Directory.systemTemp.createTempSync('picked_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final made = File('${folder.path}/1')..writeAsStringSync('1');
    final arriving = File('${folder.path}/2')..writeAsStringSync('2');
    final held = Completer<Object?>();
    picked = [
      file('content://docs/1'),
      file('content://docs/2'),
      file('content://docs/3'),
    ];
    copy = (call) => switch ((call.arguments as Map)['uri']) {
      'content://docs/1' => {'path': made.path, 'size': 1},
      _ => held.future,
    };
    final cancel = PickCancel();

    final picking = ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: false,
      multiple: true,
      cancel: cancel,
    );
    await pumpEventQueue();
    expect(methods(), ['pick', 'copy', 'copy']);
    cancel.cancel();
    final result = await picking;

    expect(result.isEmpty, isTrue);
    expect(methods(), ['pick', 'copy', 'copy', 'cancel']);
    expect(calls.last.arguments, {
      'uris': ['content://docs/1', 'content://docs/2', 'content://docs/3'],
    });
    expect(made.existsSync(), isFalse);
    held.complete({'path': arriving.path, 'size': 1});
    // The late copy is deleted by file I/O, which pumpEventQueue does not
    // wait for.
    for (var i = 0; i < 400 && arriving.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(arriving.existsSync(), isFalse);
  });

  Future<void> activityPreparing() => messenger.handlePlatformMessage(
    ChannelDocumentPicker.channelName,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('preparing')),
    (_) {},
  );

  test('says it prepares once the activity describes the picked files, '
      'and only once', () async {
    var preparing = 0;
    final described = Completer<Object?>();
    copy = (call) => {'path': '/cache/picked/1', 'size': 1};
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'pick') return await copy(call);
      await activityPreparing();
      return await described.future;
    });

    final picking = ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: false,
      multiple: true,
      onPreparing: () => preparing++,
    );
    await pumpEventQueue();
    expect(preparing, 1);
    expect(methods(), ['pick']);
    described.complete([file('content://docs/1')]);
    final result = await picking;

    expect(result.files.single.path, '/cache/picked/1');
    expect(preparing, 1);
  });

  test('a cancel while the activity describes the files ends the pick at '
      'once; its late answer copies nothing', () async {
    final described = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method != 'pick') return await copy(call);
      await activityPreparing();
      return await described.future;
    });
    final cancel = PickCancel();

    final picking = ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: false,
      multiple: true,
      cancel: cancel,
      onPreparing: cancel.cancel,
    );
    final result = await picking;
    expect(result.isEmpty, isTrue);
    described.complete([file('content://docs/1')]);
    await pumpEventQueue();

    expect(methods(), ['pick']);
  });

  test('a pick cancelled before it answered copies nothing', () async {
    picked = [file('content://docs/1')];
    final cancel = PickCancel()..cancel();

    final result = await ChannelDocumentPicker().pick(
      maxBytes: 100,
      imagesOnly: false,
      multiple: true,
      cancel: cancel,
    );

    expect(result.isEmpty, isTrue);
    expect(methods(), ['pick']);
  });

  test(
    'a copy the activity answers as cancelled ends the pick empty',
    () async {
      picked = [file('content://docs/1'), file('content://docs/2')];
      copy = (call) => switch ((call.arguments as Map)['uri']) {
        'content://docs/1' => {'path': '/cache/picked/1', 'size': 1},
        _ => throw PlatformException(code: 'cancelled'),
      };

      final result = await pick();

      expect(result.files, isEmpty);
      expect(result.failed, isEmpty);
      expect(methods(), ['pick', 'copy', 'copy', 'cancel']);
    },
  );
}
