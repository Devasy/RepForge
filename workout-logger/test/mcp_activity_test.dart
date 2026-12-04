import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/mcp/mcp_activity.dart';

import 'test_utils/mock_storage_service.dart';

void main() {
  test(
    'late writes update a closed chat without restoring a deleted chat',
    () async {
      final storage = MockStorageService();
      final activity = McpActivityStore(storage);
      addTearDown(activity.dispose);
      final id = activity.beginSession();
      await activity.record(
        id,
        title: 'Outcome pending',
        tool: 'update_routine',
      );
      await activity.endSession(id);
      Future<void> recordOutcome() => activity.recordLateWriteOutcome(
        id,
        tool: 'update_routine',
        operationId: 'op-1',
        applied: true,
      );
      await recordOutcome();
      expect(activity.chats.single.messages.last.text, startsWith('Applied'));
      expect(activity.chats.single.messages.last.text, contains('op-1'));
      await activity.delete(id);
      await recordOutcome();
      expect(await storage.getConversation(id), isNull);
    },
  );

  test(
    'retains concurrent activity and reloads it separately from Coach',
    () async {
      final storage = MockStorageService();
      await storage.saveConversation(Conversation(title: 'Coach chat'));
      final activity = McpActivityStore(storage);
      final id = activity.beginSession();
      expect(await storage.getConversation(id), isNull);

      await Future.wait([
        activity.record(id, title: 'Requested', tool: 'get_training_programs'),
        activity.record(
          id,
          title: 'Completed',
          tool: 'get_training_programs',
          details: {'name': 'Summer training'},
        ),
      ]);
      await activity.endSession(id);

      final restored = McpActivityStore(storage);
      await restored.load();
      expect(restored.chats.single.id, id);
      expect(restored.chats.single.messages.first.text, 'Requested');
      expect(
        restored.chats.single.messages.last.text,
        contains('Summer training'),
      );
    },
  );

  test(
    'redacts pairing credentials and never recreates deleted chats',
    () async {
      final storage = MockStorageService();
      final activity = McpActivityStore(storage);
      const token = 'known-secret-0123456789';
      final id = activity.beginSession(secrets: [token]);
      await activity.record(
        id,
        title: 'Completed',
        tool: 'get_training_programs',
        details: {
          'pairingCode': 'secret under a field',
          'body': 'The value is $token',
          'url': 'repforge-mcp://phone:1234?token=another-secret',
        },
      );
      final text = activity.chats.single.messages.single.text;
      for (final secret in [token, 'secret under a field', 'another-secret']) {
        expect(text, isNot(contains(secret)));
      }
      await activity.delete(id);
      await activity.record(
        id,
        title: 'Late response',
        tool: 'get_training_programs',
      );
      expect(activity.chats, isEmpty);
      expect(await storage.getConversation(id), isNull);
    },
  );
}
