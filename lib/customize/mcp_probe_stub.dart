import 'mcp_probe.dart';

/// No servers to start or ask (the web).
McpProber? get platformMcpProber => null;

/// No remote servers to start or ask (the web).
McpProber? remoteMcpProber(Object host) => null;
