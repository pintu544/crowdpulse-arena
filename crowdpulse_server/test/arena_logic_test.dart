import 'package:crowdpulse_server/src/web/routes/arena.dart';
import 'package:test/test.dart';

void main() {
  group('arena room logic', () {
    final now = DateTime.utc(2026, 12, 18, 12);

    test('state read auto-reveals a question past its deadline', () {
      final room = Room('ABCDE', 'Host', now: now);
      launchQuestion(
        room,
        question: 'Pick one',
        options: ['A', 'B'],
        correct: 1,
        seconds: 10,
        now: now,
      );

      final result = state(room, now: now.add(const Duration(seconds: 11)));

      expect(room.status, 'revealed');
      expect(result['correct'], 1);
      expect(
        result['deadlineMs'],
        now.add(const Duration(seconds: 10)).millisecondsSinceEpoch,
      );
      expect(answerQuestion(room, 'Late player', 1, now: now), 'time up');
    });

    test('expiry sweep removes idle and old ended rooms only', () {
      final roomMap = <String, Room>{
        'IDLE': Room(
          'IDLE',
          'Host',
          now: now.subtract(const Duration(hours: 2, seconds: 1)),
        ),
        'ENDED': Room('ENDED', 'Host', now: now)
          ..status = 'ended'
          ..endedAt = now.subtract(const Duration(minutes: 30, seconds: 1)),
        'ACTIVE': Room(
          'ACTIVE',
          'Host',
          now: now.subtract(const Duration(hours: 2)),
        ),
      };

      sweepExpiredRooms(roomMap, now: now);

      expect(roomMap.keys, containsAll(['ACTIVE']));
      expect(roomMap.length, 1);
    });

    test(
      'reactions enforce the allowlist, count, and retain only 24 bursts',
      () {
        final room = Room('ABCDE', 'Host', now: now);
        expect(react(room, '💥', now: now), 'bad reaction');
        for (var i = 0; i < 30; i++) {
          expect(
            react(room, '🔥', now: now.add(Duration(milliseconds: i))),
            isNull,
          );
        }

        final result = state(room, now: now);
        expect((result['reactions'] as Map)['🔥'], 30);
        expect((result['bursts'] as List), hasLength(24));
        expect(((result['bursts'] as List).first as Map)['i'], 7);
      },
    );

    test('end game exposes the answer and blocks later answers', () {
      final room = Room('ABCDE', 'Host', now: now);
      launchQuestion(
        room,
        question: 'Pick one',
        options: ['A', 'B'],
        correct: 1,
        now: now,
      );

      endGame(room, now: now.add(const Duration(seconds: 1)));

      expect(state(room, now: now)['status'], 'ended');
      expect(state(room, now: now)['correct'], 1);
      expect(answerQuestion(room, 'Player', 1, now: now), 'game ended');
    });

    test(
      'validation caps names, questions, and options and clamps option count',
      () {
        final room = Room('ABCDE', 'Host', now: now);
        launchQuestion(
          room,
          question: List.filled(250, 'Q').join(),
          options: [List.filled(100, 'A').join(), 'B', 'C', 'D', 'E', 'F', 'G'],
          correct: 99,
          now: now,
        );

        expect(
          boundedName(List.filled(50, 'N').join(), fallback: 'Guest'),
          List.filled(40, 'N').join(),
        );
        expect(room.question, hasLength(200));
        expect(room.options, hasLength(6));
        expect(room.options.first, hasLength(80));
        expect(room.correct, -1);
        expect(answerQuestion(room, 'Player', 6, now: now), 'bad choice');
      },
    );

    test('timed answers after the deadline return time up and reveal', () {
      final room = Room('ABCDE', 'Host', now: now);
      launchQuestion(
        room,
        question: 'Pick one',
        options: ['A', 'B'],
        correct: 0,
        seconds: 5,
        now: now,
      );

      expect(
        answerQuestion(
          room,
          'Player',
          0,
          now: now.add(const Duration(seconds: 5)),
        ),
        'time up',
      );
      expect(room.status, 'revealed');
    });
  });
}
