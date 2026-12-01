#!/usr/bin/env python3
"""AST checks for the Python pack, kept out of the shell validator.

Embedding these passes as heredocs inside python-validator.sh grew the file
past its structural budget and put the logic beyond the reach of ruff and of
the test suite. Here they are lintable, testable and callable from one line of
shell.

Usage: python_ast_checks.py <check> <file>
where <check> is one of: py003, py005, py006, py007, warn_py001, all, syntax.
`all` runs every check in one interpreter start and prefixes each message
with its rule (`PY003|line 5: ...`): the validator reads it once per file.
"""
from __future__ import annotations

import ast
import sys


def _parse(path: str) -> ast.Module | None:
    try:
        with open(path, encoding="utf-8") as handle:
            return ast.parse(handle.read())
    except (OSError, SyntaxError, UnicodeDecodeError):
        return None


def _handler_body(node: ast.ExceptHandler) -> list[ast.stmt]:
    body = node.body
    first = body[0] if body else None
    is_docstring = (
        isinstance(first, ast.Expr)
        and isinstance(first.value, ast.Constant)
        and isinstance(first.value.value, str)
    )
    return body[1:] if is_docstring else body


def check_py006(tree: ast.Module) -> list[str]:
    """An `except Exception` whose body only passes swallows the failure."""
    messages = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.ExceptHandler):
            continue
        if not (isinstance(node.type, ast.Name) and node.type.id == "Exception"):
            continue
        body = _handler_body(node)
        if len(body) == 1 and isinstance(body[0], ast.Pass):
            messages.append(
                f"line {node.lineno}: except Exception with an empty body - "
                "either handle it or let it propagate"
            )
    return messages


def check_py007(tree: ast.Module) -> list[str]:
    """A bare call at module level runs on import, before any caller decides to."""
    return [
        f"line {node.lineno}: module-level side effect on import - "
        'wrap in a function or an if __name__ == "__main__" guard'
        for node in tree.body
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Call)
    ]


_FUNCTIONS = (ast.FunctionDef, ast.AsyncFunctionDef)


def check_py003(tree: ast.Module) -> list[str]:
    """A public function without a return annotation, whatever its layout.

    The grep read the `def` line alone, so a signature split over lines had
    its `-> int` on another line and was reported missing (CR-373).
    """
    return [
        f"line {node.lineno}: Public function missing return type hint"
        for node in ast.walk(tree)
        if isinstance(node, _FUNCTIONS)
        and not node.name.startswith("_")
        and node.returns is None
    ]


def _is_mutable(node: ast.expr | None) -> bool:
    if isinstance(node, (ast.List, ast.Dict, ast.Set, ast.ListComp, ast.DictComp, ast.SetComp)):
        return True
    return (
        isinstance(node, ast.Call)
        and isinstance(node.func, ast.Name)
        and node.func.id in ("list", "dict", "set")
    )


def check_py005(tree: ast.Module) -> list[str]:
    """A mutable default is shared by every call. Defaults on their own line counted too."""
    messages = []
    for node in ast.walk(tree):
        if not isinstance(node, _FUNCTIONS):
            continue
        defaults = [*node.args.defaults, *node.args.kw_defaults]
        for default in defaults:
            if _is_mutable(default):
                messages.append(
                    f"line {default.lineno}: Mutable default argument - use None + assignment"
                )
    return messages


def check_warn_py001(tree: ast.Module) -> list[str]:
    """Four parameters or more, counted from the signature, not from its commas.

    One message per file, as before: the rule is advice on the file's shape.
    """
    for node in ast.walk(tree):
        if not isinstance(node, _FUNCTIONS):
            continue
        args = node.args
        count = len(args.posonlyargs) + len(args.args) + len(args.kwonlyargs)
        count += (args.vararg is not None) + (args.kwarg is not None)
        if count >= 4:
            return ["Function with 4+ parameters - consider refactoring to dataclass/object"]
    return []


CHECKS = {
    "py003": check_py003,
    "py005": check_py005,
    "py006": check_py006,
    "py007": check_py007,
    "warn_py001": check_warn_py001,
}


def check_syntax(path: str) -> int:
    """Return a distinct verdict for invalid syntax and unreadable sources."""
    try:
        with open(path, "rb") as handle:
            ast.parse(handle.read(), filename=path)
    except SyntaxError as error:
        print(
            f"line {error.lineno or 0}: column {error.offset or 0}: "
            f"invalid Python syntax: {error.msg}"
        )
        return 3
    except (OSError, UnicodeError) as error:
        detail = getattr(error, "strerror", None) or str(error)
        detail = " ".join(detail.splitlines())
        print(f"line 0: Python source cannot be read: {detail}")
        return 4
    return 0


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(f"usage: {argv[0]} <syntax|all|{'|'.join(CHECKS)}> <file>", file=sys.stderr)
        return 2
    if argv[1] == "syntax":
        return check_syntax(argv[2])
    if argv[1] == "all":
        tree = _parse(argv[2])
        for name, check in CHECKS.items() if tree is not None else ():
            rule = name.upper().replace("_", "-")
            for message in check(tree):
                print(f"{rule}|{message}")
        return 0
    if argv[1] not in CHECKS:
        print(f"usage: {argv[0]} <syntax|all|{'|'.join(CHECKS)}> <file>", file=sys.stderr)
        return 2
    tree = _parse(argv[2])
    if tree is None:
        return 0
    for message in CHECKS[argv[1]](tree):
        print(message)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
