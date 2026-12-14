"""Extract evidence from a single, explicit GitHub CLI repository mutation."""

import json
import os
import re
import shlex
import subprocess
import sys


def current_branch(cwd):
    if not isinstance(cwd, str) or not os.path.isabs(cwd):
        return None
    try:
        result = subprocess.run(
            ["/usr/bin/git", "symbolic-ref", "--quiet", "--short", "HEAD"],
            cwd=cwd,
            env={"GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"},
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=0.5,
            check=True,
        )
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    branch = result.stdout.removesuffix("\n")
    return branch if re.fullmatch(r"[A-Za-z0-9_./-]+", branch) else None


def classify(command, cwd):
    try:
        words = shlex.split(command)
    except ValueError:
        if re.match(r"\s*(?:\S*/)?gh\s", command):
            raise ValueError("Malformed GitHub CLI command")
        return {}
    if not words or os.path.basename(words[0]) != "gh":
        return {}

    args = iter(words[1:])
    evidence = {}
    positional = []
    value_flags = {
        "--repo": "repository", "-R": "repository",
        "--base": "base_branch", "-B": "base_branch",
        "--head": "branch", "-H": "branch",
        "--title": None, "-t": None,
        "--body": None, "-b": None,
    }
    unsupported = False
    for word in args:
        flag, equals, inline = word.partition("=")
        if flag in value_flags:
            value = inline if equals else next(args, "")
            key = value_flags[flag]
            if not value or value.startswith("-"):
                unsupported = True
            if key:
                if key in evidence:
                    unsupported = True
                evidence[key] = value
        elif word in ("--draft", "-d"):
            continue
        elif word.startswith("-"):
            unsupported = True
        else:
            positional.append(word)

    if positional[:2] not in (["pr", "create"], ["pr", "edit"], ["pr", "merge"]):
        if positional[:1] in (["api"], ["alias"]):
            raise ValueError("GitHub CLI API calls and aliases lack typed repository evidence")
        return {}
    if positional != ["pr", "create"] or unsupported:
        raise ValueError("Repository mutation uses an unsupported GitHub CLI form")

    # shlex only tokenizes words. Reject shell evaluation before trusting the
    # result. Literal shell punctuation inside a quoted argument is data.
    quote = None
    for character in command:
        if quote == "'":
            if character == quote:
                quote = None
        elif character == "\\":
            raise ValueError("Repository mutation contains shell escapes")
        elif character in ("$", "`"):
            raise ValueError("Repository mutation contains shell expansion")
        elif quote:
            if character == quote:
                quote = None
        elif character in ("'", '"'):
            quote = character
        elif character in ";&|()<>#\n*?[]{}~":
            raise ValueError("Repository mutation contains shell operators")
    if quote or not re.fullmatch(r"[A-Za-z0-9._-]+/[A-Za-z0-9._-]+", evidence.get("repository", "")):
        raise ValueError("Repository mutation requires an explicit owner/repo target")
    for key in ("branch", "base_branch"):
        if key in evidence and not re.fullmatch(r"[A-Za-z0-9_./-]+", evidence[key]):
            raise ValueError("Repository mutation requires a literal branch reference")
    if "branch" not in evidence:
        branch = current_branch(cwd)
        if branch:
            evidence["branch"] = branch
    return {"action": "pr.create", **evidence}


try:
    context = json.load(sys.stdin)
    args = context.get("args")
    fallback = args[0] if isinstance(args, list) and args else ""
    command = context.get("command") or context.get("cmd") or fallback
    print(json.dumps(classify(command, context.get("repository_cwd")) if isinstance(command, str) else {}))
except (ValueError, AttributeError, TypeError):
    # Only fixed diagnostics constructed above may reach the audit record.
    print(json.dumps({"error": "Repository mutation target or shell syntax is unsupported"}))
