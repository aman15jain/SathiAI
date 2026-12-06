import 'package:elderly_care_app/features/voice/presentation/voice_mic_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the mic shows on ordinary elder pages', () {
    for (final path in ['/medicines', '/medicines/today', '/medicines/abc', '/games', '/health', '/profile', '/settings', '/family']) {
      expect(voiceMicVisibleOn(path), isTrue, reason: path);
    }
  });

  test('the mic is hidden on the voice screen, calls, SOS and before sign-in', () {
    for (final path in ['/home', '/voice', '/connect/call', '/connect/chat/u1', '/emergency', '/splash', '/login', '/register', '/role-selection', '/welcome', '/welcome/intro']) {
      expect(voiceMicVisibleOn(path), isFalse, reason: path);
    }
    // A different page that merely starts with similar letters is still allowed.
    expect(voiceMicVisibleOn('/voices-of-family'), isTrue);
    expect(voiceMicVisibleOn('/emergency/contacts'), isFalse);
  });

  test('on tab pages the mic floats above the bottom bar', () {
    expect(voiceMicBottomOffset('/medicines'), greaterThan(voiceMicBottomOffset('/games')));
    expect(voiceMicBottomOffset('/medicines/today'), voiceMicBottomOffset('/games'));
  });
}
