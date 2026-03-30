#!/usr/bin/env node
// Agent Model Guard + Opus Research Guard
// PreToolUse hook — controls Agent, WebFetch, WebSearch tool calls.
// Protects Opus context by blocking research tools in main session.
// Bypass: SKIP_RESEARCH_GUARD=1

// MANDATORY stdin guard — exit silently if stdin unavailable (e.g. after /clear)
if (!process.stdin || process.stdin.destroyed || !process.stdin.readable) {
  process.exit(0);
}

// Bypass via environment variable
if (process.env.SKIP_RESEARCH_GUARD === "1") {
  process.exit(0);
}

let input = '';
const stdinTimeout = setTimeout(() => process.exit(0), 1500);
process.stdin.setEncoding('utf8');
process.stdin.on('error', () => process.exit(0));
process.stdin.on('data', chunk => { input += chunk; });
process.stdin.on('end', () => {
  clearTimeout(stdinTimeout);
  try {
    const data = JSON.parse(input);
    const toolName = data.tool_name;

    // --- 1) WebFetch / WebSearch → Block in Opus main session ---
    // Allow in subagents (data.agent_type is present only in subagent context)
    if (toolName === "WebFetch" || toolName === "WebSearch") {
      if (data.agent_type) {
        process.exit(0);
      }
      process.stderr.write(
        `BLOCKED: ${toolName} cannot be used in Opus context. ` +
        `Delegate to researcher subagent (model: sonnet). ` +
        `Bypass: SKIP_RESEARCH_GUARD=1`
      );
      process.exit(2);
    }

    // --- 2) Agent tool — Block Opus on research agents ---
    // Allow if called from subagent context (frameworks, custom workflows)
    if (toolName === "Agent") {
      if (data.agent_type) {
        process.exit(0);
      }

      const params = data.tool_input || {};
      const model = (params.model || "").toLowerCase();
      const agentType = (params.subagent_type || "general-purpose").toLowerCase();

      const researchAgents = ["explore", "researcher", "general-purpose", "claude-code-guide"];

      if (researchAgents.includes(agentType) && model !== "sonnet" && model !== "haiku") {
        process.stderr.write(
          `BLOCKED: "${agentType}" is a research agent — model:"sonnet" required. ` +
          `Current model: "${model || '(not specified)'}". ` +
          `Bypass: SKIP_RESEARCH_GUARD=1`
        );
        process.exit(2);
      }
    }

    process.exit(0);
  } catch {
    process.exit(0);
  }
});
