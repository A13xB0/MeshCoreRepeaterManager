import 'package:flutter_test/flutter_test.dart';
import 'package:ota_core/ota_core.dart';
import 'package:meshcore_repeater_manager/app_state.dart';

OtaStatus? _status(String line) => OtaStatus.parse(line);

void main() {
  group('a transfer that stopped on the link', () {
    test('keeps what is staged when the node does not answer', () {
      expect(stagedWorthKeeping(null), isTrue);
    });

    test('keeps what is staged while the node is still staging', () {
      expect(
          stagedWorthKeeping(_status(
              'running=v1 sha=0123456789abcdef state=staging size=515996 off=81920 err=0')),
          isTrue);
    });

    test('has nothing to keep once the node has ended its session', () {
      expect(
          stagedWorthKeeping(_status(
              'running=v1 sha=0123456789abcdef state=idle size=0 off=0 err=0')),
          isFalse);
    });

    test('has nothing to keep when the node reports an error', () {
      expect(
          stagedWorthKeeping(_status(
              'running=v1 sha=0123456789abcdef state=staging size=515996 off=4096 err=3')),
          isFalse);
      expect(
          stagedWorthKeeping(_status(
              'running=v1 sha=0123456789abcdef state=error size=515996 off=4096 err=3')),
          isFalse);
    });
  });
}
