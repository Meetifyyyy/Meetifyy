import 'package:meetifyy_api/meetifyy_api.dart';

const String notAMemberCode = 'NOT_A_MEMBER';
const int maxGroupMembers = 50;
const String groupFullCode = 'GROUP_FULL';
const String groupFullMessage =
    'This group is full. A group can have up to $maxGroupMembers members.';

typedef MembershipSnapshot = ({bool isMember, String? membershipChangedAt});

int _parseMs(String? iso) {
  if (iso == null || iso.isEmpty) return 0;
  return DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0;
}

/// Whether a statement stamped [incomingChangedAt] may overwrite what is held
/// (`groupMembership.js` `isCurrentMembership`).
bool isCurrentMembership(
  String? heldChangedAt,
  String? incomingChangedAt,
) {
  final incoming = _parseMs(incomingChangedAt);
  if (incoming <= 0) return true;
  return incoming >= _parseMs(heldChangedAt);
}

/// Picks the fresher membership statement between two sources (conversation list
/// vs history endpoint). When timestamps tie but disagree, `isMember: false` wins.
MembershipSnapshot? newerMembership(
  MembershipSnapshot? a,
  MembershipSnapshot? b,
) {
  if (b == null) return a;
  if (a == null) return b;
  final ta = _parseMs(a.membershipChangedAt);
  final tb = _parseMs(b.membershipChangedAt);
  if (ta == tb) {
    if (a.isMember == b.isMember) return a;
    return (isMember: false, membershipChangedAt: a.membershipChangedAt);
  }
  return tb > ta ? b : a;
}

/// Renders system departure messages viewer-relatively (`GroupChatArea.jsx`
/// `departureLineFor`): e.g. `"@<actor> removed you from the group"` or
/// `"You left the group"`.
String formatSystemMessageText(ChatMessage message, String? viewerId) {
  final event = JsonReader.mapOrNull(message.payload['event']);
  if (event != null && viewerId != null && viewerId.isNotEmpty) {
    final kind = JsonReader.stringOrNull(event, 'kind');
    final targetId = JsonReader.stringOrNull(event, 'targetId');
    final actorId = JsonReader.stringOrNull(event, 'actorId');
    final actorHandle = JsonReader.stringOrNull(event, 'actorUsername');
    if (kind == 'member_removed' && targetId == viewerId) {
      if (actorHandle != null && actorHandle.isNotEmpty) {
        return '@$actorHandle removed you from the group';
      }
      return 'You were removed from the group';
    }
    if (kind == 'member_left' && actorId == viewerId) {
      return 'You left the group';
    }
  }
  return message.text;
}
