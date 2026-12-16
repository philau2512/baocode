import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/kernel/kernel_event.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/remote_mcp/remote_mcp_kernel.dart';
import 'package:baocode/remote_mcp/workspace_mcp_tools.dart';
import 'package:bao_remote/acp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mirrors running -> succeeded tool call events', () async {
    final kernel = RemoteMcpKernel(
      turnIdleDuration: const Duration(milliseconds: 50),
    );
    final events = <KernelEvent>[];
    final sub = kernel.events.listen(events.add);

    final result = await kernel.runToolCall(
      const McpToolCallMeta(
        name: 'read_file',
        kind: ToolKind.read,
        target: 'main.dart',
        path: 'lib/main.dart',
        arguments: {'path': 'lib/main.dart'},
        sessionId: 'sess-1',
      ),
      () async => const RemoteMcpToolResult.text('1: void main() {}'),
    );

    expect(result.isError, isFalse);
    expect(result.text, '1: void main() {}');

    await Future<void>.delayed(const Duration(milliseconds: 80));
    await sub.cancel();
    kernel.dispose();

    expect(events.whereType<TurnStarted>(), hasLength(1));
    final upserted = events.whereType<ItemUpserted>().single;
    expect((upserted.item as ToolCallItem).status, ToolStatus.running);
    final completed = events.whereType<ItemCompleted>().single;
    expect((completed.item as ToolCallItem).status, ToolStatus.succeeded);
    expect((completed.item as ToolCallItem).output, '1: void main() {}');
    expect(events.whereType<TurnEnded>(), hasLength(1));
  });

  test('gates command tool call behind ApprovalRequest when required', () async {
    final kernel = RemoteMcpKernel(
      turnIdleDuration: const Duration(milliseconds: 50),
    );
    final approvals = <InteractionRequest>[];
    final sub = kernel.events.listen((e) {
      if (e is InteractionRequested) {
        approvals.add(e.request);
        kernel.answer(
          e.request.id,
          const ApprovalAnswer(ApprovalDecision.deny, message: 'Not now'),
        );
      }
    });

    var executed = false;
    final result = await kernel.runToolCall(
      const McpToolCallMeta(
        name: 'run_command',
        kind: ToolKind.command,
        target: 'rm -rf temp',
        arguments: {'command': 'rm -rf temp'},
        requiresApproval: true,
      ),
      () async {
        executed = true;
        return const RemoteMcpToolResult.text('ok');
      },
      requireApproval: true,
    );

    expect(executed, isFalse);
    expect(result.isError, isTrue);
    expect(result.text, 'Not now');
    expect(approvals, hasLength(1));

    await sub.cancel();
    kernel.dispose();
  });
}
