import 'dart:async';

import 'package:bao_remote/acp.dart';
import 'package:flutter/material.dart';

import '../chat/chat_models.dart';
import '../kernel/agent_kernel.dart';
import '../kernel/kernel_event.dart';
import '../kernel/kernel_types.dart';
import 'workspace_mcp_tools.dart';

/// Virtual [AgentKernel] driven by incoming Remote MCP `tools/call` requests.
///
/// Every tool call from an external MCP client (e.g. ChatGPT Web or Claude Web)
/// is mirrored as live [KernelEvent]s (`TurnStarted`, `ItemUpserted`,
/// `ItemCompleted`, `FileEdited`, `InteractionRequested`) so Baocode's native
/// chat UI renders the work in real time.
class RemoteMcpKernel implements AgentKernel {
  RemoteMcpKernel({
    String? sessionId,
    this.approvalTimeout = const Duration(seconds: 120),
    this.turnIdleDuration = const Duration(seconds: 4),
  }) : _sessionId = sessionId;

  final Duration approvalTimeout;
  final Duration turnIdleDuration;

  final StreamController<KernelEvent> _events =
      StreamController<KernelEvent>.broadcast();
  final Map<String, Completer<ApprovalAnswer>> _pendingApprovals = {};
  final Completer<void> _stopped = Completer<void>();

  String? _sessionId;
  int _seq = 0;
  int _turnCounter = 0;
  int _itemCounter = 0;
  int _requestCounter = 0;
  String? _activeTurnId;
  DateTime? _turnStartedAt;
  Timer? _turnIdleTimer;
  bool _alwaysApproveShell = false;
  bool _disposed = false;

  @override
  late final KernelDescriptor descriptor = KernelDescriptor(
    id: 'remote-mcp',
    label: 'Remote MCP',
    icon: Icons.hub_outlined,
    description: 'External MCP client session',
    create: (_) => this,
  );

  @override
  Stream<KernelEvent> get events => _events.stream;

  @override
  KernelHealth get health => _disposed
      ? const KernelHealth(KernelHealthStatus.failed, message: 'Closed')
      : const KernelHealth(KernelHealthStatus.ready);

  @override
  String? get sessionId => _sessionId;

  @override
  Future<void> get stopped => _stopped.future;

  bool get alwaysApproveShell => _alwaysApproveShell;

  void _emit(KernelEvent event) {
    if (_disposed || _events.isClosed) return;
    _events.add(event);
  }

  int _nextSeq() => ++_seq;

  void _ensureTurnStarted() {
    _turnIdleTimer?.cancel();
    if (_activeTurnId == null) {
      final turnId = 'mcp-turn-${++_turnCounter}';
      _activeTurnId = turnId;
      _turnStartedAt = DateTime.now();
      _emit(TurnStarted(_nextSeq(), turnId, unprompted: true));
    }
  }

  void _scheduleTurnIdleEnd() {
    _turnIdleTimer?.cancel();
    _turnIdleTimer = Timer(turnIdleDuration, _endActiveTurn);
  }

  void _endActiveTurn({bool interrupted = false}) {
    _turnIdleTimer?.cancel();
    _turnIdleTimer = null;
    final turnId = _activeTurnId;
    if (turnId == null) return;
    _activeTurnId = null;
    final startedAt = _turnStartedAt;
    _turnStartedAt = null;
    _emit(
      TurnEnded(
        _nextSeq(),
        turnId,
        interrupted: interrupted,
        worked: startedAt == null ? null : DateTime.now().difference(startedAt),
        finishedAt: DateTime.now(),
      ),
    );
  }

  /// Executes [run] while mirroring the tool lifecycle into the chat feed.
  Future<RemoteMcpToolResult> runToolCall(
    McpToolCallMeta meta,
    Future<RemoteMcpToolResult> Function() run, {
    bool requireApproval = false,
  }) async {
    if (_disposed) {
      return const RemoteMcpToolResult.text(
        'Remote MCP session is closed.',
        isError: true,
      );
    }

    _sessionId ??= meta.sessionId;
    _ensureTurnStarted();
    final itemId = 'mcp-item-${++_itemCounter}';

    _emit(
      ItemUpserted(
        _nextSeq(),
        itemId,
        ToolCallItem(
          kind: meta.kind,
          target: meta.target,
          path: meta.path,
          detail: meta.detail,
          label: meta.name,
          input: meta.arguments,
          status: ToolStatus.running,
        ),
        streaming: true,
      ),
    );

    if (requireApproval && meta.requiresApproval && !_alwaysApproveShell) {
      final reqId = 'mcp-req-${++_requestCounter}';
      final completer = Completer<ApprovalAnswer>();
      _pendingApprovals[reqId] = completer;

      _emit(
        InteractionRequested(
          _nextSeq(),
          ApprovalRequest(
            id: reqId,
            title: 'Remote MCP: ${meta.name}',
            toolName: meta.name,
            preview: meta.kind == ToolKind.command
                ? CommandPreview(meta.target)
                : TextPreview(meta.target),
            alwaysAllowLabel: 'Always allow commands in this session',
          ),
        ),
      );

      final decision = await completer.future.timeout(
        approvalTimeout,
        onTimeout: () => const ApprovalAnswer(
          ApprovalDecision.deny,
          message: 'Approval timed out.',
        ),
      );
      _pendingApprovals.remove(reqId);
      _emit(InteractionResolved(_nextSeq(), reqId));

      if (decision.decision == ApprovalDecision.deny) {
        final reason = decision.message ?? 'Denied by user in Baocode.';
        _emit(
          ItemCompleted(
            _nextSeq(),
            itemId,
            item: ToolCallItem(
              kind: meta.kind,
              target: meta.target,
              path: meta.path,
              detail: meta.detail,
              label: meta.name,
              input: meta.arguments,
              status: ToolStatus.denied,
              output: reason,
            ),
          ),
        );
        _scheduleTurnIdleEnd();
        return RemoteMcpToolResult.text(reason, isError: true);
      }

      if (decision.decision == ApprovalDecision.allowAlways) {
        _alwaysApproveShell = true;
      }
    }

    RemoteMcpToolResult result;
    try {
      result = await run();
    } on Object catch (error) {
      result = RemoteMcpToolResult.text('Tool failed: $error', isError: true);
    }

    _emit(
      ItemCompleted(
        _nextSeq(),
        itemId,
        item: ToolCallItem(
          kind: meta.kind,
          target: meta.target,
          path: meta.path,
          detail: meta.detail,
          label: meta.name,
          input: meta.arguments,
          status: result.isError ? ToolStatus.failed : ToolStatus.succeeded,
          output: result.text,
        ),
      ),
    );
    _scheduleTurnIdleEnd();
    return result;
  }

  /// Records a file edit event so Baocode's review/diff UI tracks MCP changes.
  void recordFileChange(FileChange change, {String? originalContent}) {
    _emit(
      FileEdited(
        _nextSeq(),
        change,
        turnId: _activeTurnId,
        original: originalContent == null ? null : OriginalText(originalContent),
      ),
    );
  }

  @override
  void answer(String requestId, InteractionAnswer answer) {
    final completer = _pendingApprovals.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    if (answer is ApprovalAnswer) {
      completer.complete(answer);
    } else {
      completer.complete(const ApprovalAnswer(ApprovalDecision.deny));
    }
  }

  @override
  void send(KernelTurn turn) {
    if (_disposed) return;
    _emit(TurnStarted(_nextSeq(), turn.id));
    final replyId = 'mcp-note-${++_itemCounter}';
    _emit(
      ItemUpserted(
        _nextSeq(),
        replyId,
        const AssistantTextItem(
          'This thread mirrors tool calls from an external Remote MCP client. '
          'Use the Remote MCP status popover to pause or disconnect.',
        ),
      ),
    );
    _emit(ItemCompleted(_nextSeq(), replyId));
    _emit(TurnEnded(_nextSeq(), turn.id, finishedAt: DateTime.now()));
  }

  @override
  void cancel() {
    for (final completer in _pendingApprovals.values) {
      if (!completer.isCompleted) {
        completer.complete(
          const ApprovalAnswer(
            ApprovalDecision.deny,
            message: 'Cancelled from Baocode.',
          ),
        );
      }
    }
    _pendingApprovals.clear();
    _endActiveTurn(interrupted: true);
  }

  @override
  void restart() {}

  @override
  void prepare() {}

  @override
  void release() {}

  @override
  void dispose() {
    if (_disposed) return;
    cancel();
    _disposed = true;
    _events.close();
    if (!_stopped.isCompleted) _stopped.complete();
  }
}
