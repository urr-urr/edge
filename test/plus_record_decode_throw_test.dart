// A record whose decoding throws is one record's problem: the ones behind it
// in the same batch are still banked, and its own bytes reach the archive
// before the burst is ACKed.

import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_protocol/openstrap_protocol.dart';

Uint8List _record(int ts, int counter) {
  final inner = Uint8List(89);
  inner[0] = PacketType.historicalData;
  inner[1] = Record.r24;
  ByteData.sublistView(inner)
    ..setUint32(3, counter, Endian.little)
    ..setUint32(7, ts, Endian.little);
  return inner;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(BleEngine.resetBandClaimForTest);
  tearDown(BleEngine.resetBandClaimForTest);

  test('the records behind it survive, and its bytes are archived', () {
    fakeAsync((async) {
      final committed = <int>[];
      final archived = <ArchiveRecord>[];
      final engine = BleEngine(
        onRecord: (_, _) async {},
        onState: (_) {},
        // Stands in for a decoder that throws on the second record: this line
        // is written while a record is being read.
        log: (s) {
          if (s.contains('[SPO2]') && s.contains('count=2 ')) {
            throw RangeError('decoder');
          }
        },
      );
      engine.debugInstallFakeLink(
        onWrite: (_) async => true,
        listening: true,
        onCommit: (raws, samples, token,
            {archives, ecgRawPackets, deviceFamily}) async {
          committed.addAll([for (final r in raws) r.counter]);
          archived.addAll(archives ?? const []);
        },
      );
      engine.debugClaimHistoryTask();
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 3600;
      for (var i = 1; i <= 5; i++) {
        engine.debugReceiveFrame(Frame(_record(ts + i, i), true, true));
      }
      async.elapse(const Duration(milliseconds: 10));
      engine.debugDrain!.flush();
      async.elapse(const Duration(milliseconds: 10));

      expect(committed, [1, 3, 4, 5]);
      expect(archived.single.counter, 2);
      expect(archived.single.reason, 'undecodable_rec_v24');
    });
  });
}
