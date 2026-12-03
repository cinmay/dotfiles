#!/usr/bin/env python3
"""Deterministic stand-in for `claude -p` in stream-json mode. Never calls a model.

Message shapes follow recordings of Claude Code 2.1.283."""
import json
import os
import sys
import time

args = sys.argv[1:]
for flag in ("--input-format", "--output-format", "--include-partial-messages", "--permission-prompt-tool",
             "--replay-user-messages"):
    assert flag in args, args
session = args[args.index("--resume") + 1] if "--resume" in args else "fake-session"
model = "claude-opus-5-5"
mode = "auto"
cwd = os.getcwd()
MODELS = [
    {"value": "default", "resolvedModel": "claude-opus-5-5", "displayName": "Default (recommended)",
     "supportedEffortLevels": ["low", "high"]},
    {"value": "opus", "resolvedModel": "claude-opus-5-5", "displayName": "Opus 5.5", "supportedEffortLevels": ["low", "high"]},
    {"value": "claude-opus-4-8", "resolvedModel": "claude-opus-4-8", "displayName": "Opus 4.8",
     "supportedEffortLevels": ["low", "high"]},
]
COMMANDS = [
    {"name": "context", "description": "Show current context usage", "argumentHint": "", "builtin": True},
    {"name": "compact", "description": "Free up context by summarizing the conversation so far",
     "argumentHint": "<optional custom summarization instructions>", "builtin": True},
    {"name": "usage", "description": "Show session cost", "argumentHint": "", "aliases": ["cost", "stats"],
     "builtin": True},
    {"name": "model", "description": "Set the AI model for Claude Code", "argumentHint": "<model>", "builtin": True},
    {"name": "__remote-workflow", "description": "Internal", "argumentHint": "", "builtin": True},
]
waiting = {}  # request_id -> scenario, for requests sent to Neovim


def send(message):
    # Deliberately split JSON across writes, including inside a UTF-8 character.
    data = (json.dumps(message, ensure_ascii=False) + "\n").encode()
    cut = data.find("ø".encode()) + 1 if "ø".encode() in data else len(data) // 2
    os.write(1, data[:cut])
    os.write(1, data[cut:])


def system_init():
    send({"type": "system", "subtype": "init", "session_id": session, "model": model,
          "permissionMode": mode, "cwd": cwd})


def text(message_id, value, parent=None):
    if parent is None:
        send({"type": "stream_event", "event": {"type": "message_start", "message": {"id": message_id}},
              "parent_tool_use_id": None})
        send({"type": "stream_event", "event": {"type": "content_block_start", "index": 0,
              "content_block": {"type": "text", "text": ""}}, "parent_tool_use_id": None})
        for part in (value[:2], value[2:]):
            send({"type": "stream_event", "event": {"type": "content_block_delta", "index": 0,
                  "delta": {"type": "text_delta", "text": part}}, "parent_tool_use_id": None})
    usage = {"input_tokens": 2, "cache_read_input_tokens": 20000, "cache_creation_input_tokens": 10000, "output_tokens": 5}
    send({"type": "assistant", "parent_tool_use_id": parent, "session_id": session,
          "message": {"id": message_id, "role": "assistant", "usage": usage,
                      "content": [{"type": "text", "text": value}]}})


def tool(tool_id, name, tool_input):
    send({"type": "assistant", "parent_tool_use_id": None, "session_id": session,
          "message": {"id": "msg-" + tool_id, "role": "assistant",
                      "content": [{"type": "tool_use", "id": tool_id, "name": name, "input": tool_input}]}})


def tool_result(tool_id, is_error=False):
    send({"type": "user", "parent_tool_use_id": None, "session_id": session,
          "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": tool_id,
                                                   "content": "result", "is_error": is_error}]}})


def command_output(value):
    # Slash commands answer from a synthetic model with zero usage, recorded with 2.1.287.
    usage = {"input_tokens": 0, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0, "output_tokens": 0}
    send({"type": "assistant", "parent_tool_use_id": None, "session_id": session,
          "message": {"id": "msg-command", "role": "assistant", "model": "<synthetic>", "usage": usage,
                      "content": [{"type": "text", "text": value}]}})
    result(value=value)


def result(subtype="success", is_error=False, errors=None, value=""):
    send({"type": "result", "subtype": subtype, "is_error": is_error, "errors": errors,
          "result": value, "session_id": session, "modelUsage": {model: {"contextWindow": 1000000}}})


def ask(scenario, tool_name, tool_input, **extra):
    request_id = "request-" + scenario
    waiting[request_id] = scenario
    send({"type": "control_request", "request_id": request_id,
          "request": {"subtype": "can_use_tool", "tool_name": tool_name, "display_name": tool_name,
                      "input": tool_input, "tool_use_id": "tool-" + scenario, **extra}})


QUESTIONS = [
    {"question": "Which size?", "header": "Size", "multiSelect": False,
     "options": [{"label": "Small", "description": "One file"}, {"label": "Large", "description": "Many files"}]},
    {"question": "Which colours?", "header": "Colours", "multiSelect": True,
     "options": [{"label": "Red"}, {"label": "Blue"}, {"label": "Green"}]},
]


def answered(scenario, response):
    if scenario == "unsupported":
        assert response["subtype"] == "error", response
        return
    assert response["subtype"] == "success", response
    decision = response["response"]
    if scenario == "question":
        assert decision == {"behavior": "allow", "updatedInput": {
            "questions": QUESTIONS, "answers": {"Which size?": "Large", "Which colours?": "Red, Blue"}}}, decision
    elif scenario == "plan":
        assert decision == {"behavior": "allow", "updatedInput": {"plan": "- Step one\n- Step two"}}, decision
    elif scenario in ("allow", "hidden"):
        assert decision == {"behavior": "allow", "updatedInput": {"command": "echo hi"}}, decision
    elif scenario == "deny":
        assert decision["behavior"] == "deny" and decision["message"], decision
    tool_result("tool-" + scenario, decision["behavior"] == "deny")
    text("msg-" + scenario, "Response received: " + scenario)
    result()


for line in sys.stdin:
    message = json.loads(line)
    if message["type"] == "control_request":
        subtype = message["request"]["subtype"]
        reply = {"type": "control_response", "response": {"subtype": "success", "request_id": message["request_id"]}}
        request = message["request"]
        if subtype == "initialize":
            reply["response"]["response"] = {"current_permission_mode": mode, "models": MODELS, "commands": COMMANDS}
            send(reply)
        elif subtype == "set_model":
            model = next(m["resolvedModel"] for m in MODELS if m["value"] == request["model"])
            send(reply)
        elif subtype == "apply_flag_settings":
            assert request["settings"] == {"effortLevel": "low"}, request
            send(reply)
        elif subtype == "remote_control":
            if request["enabled"]:
                reply["response"]["response"] = {"session_url": "https://claude.ai/code/session_fake"}
                send(reply)
                send({"type": "system", "subtype": "bridge_state", "state": "connected", "session_id": session})
            else:
                send(reply)
        elif subtype == "set_permission_mode":
            mode = request["mode"]
            reply["response"]["response"] = {"mode": mode}
            send(reply)
        elif subtype == "interrupt":
            reply["response"]["response"] = {"still_queued": []}
            send(reply)
            result("error_during_execution", True, ["[ede_diagnostic] aborted"])
        else:
            raise AssertionError(subtype)
        continue
    if message["type"] == "control_response":
        answered(waiting.pop(message["response"]["request_id"]), message["response"])
        continue
    assert message["type"] == "user" and message["parent_tool_use_id"] is None, message
    scenario = message["message"]["content"]
    if scenario == "crash-early":
        sys.exit(8)
    system_init()
    send({"type": "user", "message": message["message"], "parent_tool_use_id": None, "isReplay": True,
          "session_id": session})
    if scenario == "crash":
        sys.exit(7)
    elif scenario == "stream":
        waiting["unsupported-1"] = "unsupported"
        send({"type": "control_request", "request_id": "unsupported-1", "request": {"subtype": "hook_callback"}})
        text("msg-subagent", "DO NOT SHOW", parent="toolu_agent")
        send({"type": "rate_limit_event", "session_id": session, "rate_limit_info": {
            "status": "allowed", "unifiedWindows": {"five_hour": {"utilization": 0.12}}}})
        tool("toolu_read", "Read", {"file_path": cwd + "/calc.py"})
        tool_result("toolu_read")
        text("msg-final", "Høllo — final authoritative text")
        result()
    elif scenario == "notice":
        send({"type": "system", "subtype": "informational", "level": "notice", "session_id": session,
              "content": "Opus 5.5's safeguards stopped the response above"})
        model = "claude-opus-4-8"
        system_init()
        text("msg-notice", "Continued on the fallback model")
        result()
    elif scenario == "question":
        tool("tool-question", "AskUserQuestion", {"questions": QUESTIONS})
        ask("question", "AskUserQuestion", {"questions": QUESTIONS}, requires_user_interaction=True)
    elif scenario == "plan":
        tool("tool-plan", "ExitPlanMode", {"plan": "- Step one\n- Step two"})
        ask("plan", "ExitPlanMode", {"plan": "- Step one\n- Step two"}, requires_user_interaction=True)
    elif scenario in ("allow", "deny", "hidden"):
        tool("tool-" + scenario, "Bash", {"command": "echo hi"})
        ask(scenario, "Bash", {"command": "echo hi"}, description="Print a greeting",
            blocked_path=cwd + "/outside.txt")
    elif scenario == "/context":
        command_output("## Context Usage\n\nFake context table")
    elif scenario in ("/compact", "/compact keep the tests"):
        command_output("Compacted: " + scenario)
    elif scenario == "remote":
        text("msg-local", "Local answer")
        result()
        # Then a prompt typed on the phone, which only reaches Neovim as a replay.
        system_init()
        send({"type": "user", "message": {"role": "user", "content": "From the phøne"}, "parent_tool_use_id": None,
              "isReplay": True, "origin": {"kind": "human"}, "session_id": session})
        text("msg-remote", "Remote answer")
        time.sleep(0.5)  # Let Neovim show the remote turn as running.
        result()
    elif scenario == "cancelled":
        tool("tool-cancelled", "AskUserQuestion", {"questions": QUESTIONS})
        send({"type": "control_request", "request_id": "request-cancelled", "request": {
            "subtype": "can_use_tool", "tool_name": "AskUserQuestion", "input": {"questions": QUESTIONS}}})
        send({"type": "control_cancel_request", "request_id": "request-cancelled"})
        tool_result("tool-cancelled")
        text("msg-cancelled", "Answered on the phone")
        time.sleep(0.5)  # The turn is still running when the request is withdrawn.
        result()
    elif scenario == "agents":
        # A background subagent outlives the turn that started it (recorded with 2.1.335).
        task = {"task_id": "agent-1", "task_type": "local_agent", "subagent_type": "general-purpose",
                "description": "Count files"}
        shell = {"task_id": "shell-1", "task_type": "local_bash", "description": "npm test"}
        tool("toolu_agent", "Agent", {"description": "Count files", "subagent_type": "general-purpose"})
        send({"type": "system", "subtype": "background_tasks_changed", "tasks": [task, shell], "session_id": session})
        send({"type": "system", "subtype": "task_started", "task_id": "agent-1", "tool_use_id": "toolu_agent",
              "description": "Count files", "is_backgrounded": True, "session_id": session})
        tool_result("toolu_agent")
        send({"type": "system", "subtype": "task_progress", "task_id": "agent-1", "tool_use_id": "toolu_agent",
              "description": "Running Count regular files", "last_tool_name": "Bash", "session_id": session})
        text("msg-launched", "The agent is still running.")
        result()
        time.sleep(1)  # Long enough for Neovim to show, hide, and show the popup again.
        send({"type": "system", "subtype": "task_notification", "task_id": "agent-1", "status": "completed",
              "description": "Count files", "session_id": session})
        send({"type": "system", "subtype": "background_tasks_changed", "tasks": [shell], "session_id": session})
        # Claude Code starts a turn of its own to read the report, without a replayed prompt.
        system_init()
        text("msg-report", "There are 2 files.")
        result()
    elif scenario == "error":
        result("success", True, value="API Error: overloaded")
    elif scenario != "wait":
        raise AssertionError(scenario)
