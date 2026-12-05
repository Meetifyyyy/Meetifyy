import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

// Every failure's `message` is printed on screens as it is, so it must always
// be a short sentence for a person. Technical text lives in `detail` only.
void main() {
  const dioText =
      "The connection errored: Failed host lookup: 'dev-api.meetifyy.app' This indicates an error which most likely cannot be solved by the library.";
  final failures = <ApiFailure>[
    const NetworkFailure(dioText),
    const TimeoutFailure(),
    const CancelledFailure(),
    const SessionExpiredFailure(),
    const DecodeFailure("GET /api/messages/c1/media: type 'Null' is not a subtype of type 'String' in type cast"),
    const HttpFailure(status: 500, message: 'Internal server error'),
    const HttpFailure(status: 502, message: '<html><body>Bad gateway</body></html>'),
    const HttpFailure(status: 400, message: 'PrismaClientKnownRequestError: Invalid `prisma.message.findMany()` invocation'),
    const HttpFailure(status: 404, message: 'Cannot GET /api/messages/c1/media'),
    const HttpFailure(status: 418, message: 'API error 418'),
  ];

  test('no failure ever carries technical text in its message', () {
    for (final f in failures) {
      expect(isPersonReadable(f.message), isTrue, reason: '${f.runtimeType}: "${f.message}"');
      expect(f.message.length, lessThanOrEqualTo(60), reason: f.message);
    }
  });

  test('the technical cause is kept for logs', () {
    expect(const NetworkFailure(dioText).detail, dioText);
    expect(const NetworkFailure(dioText).toString(), contains('Failed host lookup'));
    expect(const DecodeFailure('shape').detail, 'shape');
    expect(const HttpFailure(status: 500, message: 'boom').detail, 'boom');
  });

  test('a short 4xx sentence from the server is still shown as it is', () {
    expect(const HttpFailure(status: 400, message: 'Title is too long').message, 'Title is too long');
    expect(const HttpFailure(status: 409, message: 'You already joined this community').message,
        'You already joined this community');
    expect(const HttpFailure(status: 500, message: 'Title is too long').message, genericFailureMessage);
  });
}
