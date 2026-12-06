#!/usr/bin/env python3
"""AST checks for the Python pack, kept out of the shell validator.

Embedding these passes as heredocs inside python-validator.sh grew the file
past its structural budget and put the logic beyond the reach of ruff and of
the test suite. Here they are lintable, testable and callable from one line of
shell.

Usage: python_ast_checks.py <check> <file>
where <check> is one of: py002, py003, py005, py006, py007, warn_py001,
god001, nest001, sec002, sec003, all, syntax, pack. `pack` is what the
validator calls: PY008, PY001 and every check above in one start.
`all` runs every check in one interpreter start and prefixes each message
with its rule (`PY003|line 5: ...`): the validator reads it once per file.
"""
from __future__ import annotations

import ast
import contextlib
import io
import os
import re
import sys
import tokenize

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from python_names import short_names  # noqa: E402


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


_SQL_SHAPE = re.compile(
    r"\b(SELECT\s+.+?\s+FROM|INSERT\s+INTO|UPDATE\s+\S+\s+SET|DELETE\s+FROM)\b",
    re.IGNORECASE | re.DOTALL,
)
_SQL_SINKS = {"execute", "executemany", "executescript", "raw", "query",
              "exec_driver_sql", "read_sql", "read_sql_query", "text"}
_SHELL_CALLS = {"run", "call", "check_call", "check_output", "Popen"}


def _literal(node: ast.expr | None) -> bool:
    """A value the author wrote whole: a string, or an f-string with no field."""
    if isinstance(node, ast.Constant):
        return True
    return isinstance(node, ast.JoinedStr) and not any(
        isinstance(part, ast.FormattedValue) for part in node.values
    )


def _text_of(node: ast.expr) -> str:
    """The SQL a node spells, with every field left out."""
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    if isinstance(node, ast.JoinedStr):
        return " ".join(_text_of(part) for part in node.values)
    if isinstance(node, ast.BinOp):
        return f"{_text_of(node.left)} {_text_of(node.right)}"
    return ""


def _assembled_sql(node: ast.expr) -> bool:
    """SQL text with a value spliced in: f-string field, %, + or .format."""
    if isinstance(node, ast.JoinedStr):
        return not _literal(node) and bool(_SQL_SHAPE.search(_text_of(node)))
    if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Mod, ast.Add)):
        spliced = not (_literal(node.left) and _literal(node.right))
        return spliced and bool(_SQL_SHAPE.search(_text_of(node)))
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
        owner = node.func.value
        return node.func.attr == "format" and bool(_SQL_SHAPE.search(_text_of(owner)))
    return False


def _callee(node: ast.Call) -> str:
    func = node.func
    if isinstance(func, ast.Attribute):
        return func.attr
    return func.id if isinstance(func, ast.Name) else ""


def _scopes(tree: ast.Module) -> list[ast.AST]:
    return [tree, *(n for n in ast.walk(tree) if isinstance(n, _FUNCTIONS))]


def _bindings(scope: ast.AST) -> dict[str, ast.expr]:
    """Each name's last single-target assignment in this scope."""
    bound: dict[str, ast.expr] = {}
    for node in ast.walk(scope):
        if isinstance(node, ast.Assign) and len(node.targets) == 1:
            target = node.targets[0]
            if isinstance(target, ast.Name):
                bound[target.id] = node.value
    return bound


def _spliced_sql_call(node: ast.AST, bound: dict[str, ast.expr]) -> bool:
    if not (isinstance(node, ast.Call) and node.args and _callee(node) in _SQL_SINKS):
        return False
    query = node.args[0]
    if isinstance(query, ast.Name):
        query = bound.get(query.id, query)
    return _assembled_sql(query)


def check_sec003(tree: ast.Module) -> list[str]:
    """A database call fed SQL with a value spliced in, directly or by a name."""
    for scope in _scopes(tree):
        bound = _bindings(scope)
        for node in ast.walk(scope):
            if _spliced_sql_call(node, bound):
                return [f"line {node.lineno}: SQL built by f-string, %, + or .format"
                        " - bind the values as parameters"]
    return []


def _shell_out(node: ast.Call) -> bool:
    name = _callee(node)
    first = node.args[0] if node.args else None
    if name in ("eval", "exec") and isinstance(node.func, ast.Name):
        return not _literal(first)
    if name in ("system", "popen") and isinstance(node.func, ast.Attribute):
        return not _literal(first)
    shell = any(k.arg == "shell" and isinstance(k.value, ast.Constant) and k.value.value is True
                for k in node.keywords)
    return name in _SHELL_CALLS and shell and not _literal(first)


def check_sec002(tree: ast.Module) -> list[str]:
    """eval/exec, os.system or a shell=True subprocess fed a value."""
    for node in ast.walk(tree):
        if isinstance(node, ast.Call) and _shell_out(node):
            return [f"line {node.lineno}: Data executed as code"
                    " - never eval or shell out with values you did not author"]
    return []


def check_py002(tree: ast.Module) -> list[str]:
    """A function past 25 lines, the limit packs/python/pack.yml states."""
    messages = []
    for node in ast.walk(tree):
        if isinstance(node, _FUNCTIONS):
            body_lines = node.end_lineno - node.lineno
            if body_lines > 25:
                messages.append(f"line {node.lineno}: function {node.name}() is {body_lines}"
                                " lines - consider extracting")
    return messages


def check_god001(tree: ast.Module) -> list[str]:
    """A class spanning more than 300 lines."""
    messages = []
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            span = (node.end_lineno or node.lineno) - node.lineno
            if span > 300:
                messages.append(f"line {node.lineno}: class {node.name} spans {span} lines"
                                " (max 300): too many responsibilities, extract collaborators")
    return messages


_CONTROL = (ast.If, ast.For, ast.While, ast.With, ast.AsyncFor, ast.AsyncWith, ast.Try)


def _depth(node: ast.AST, level: int = 0) -> int:
    here = level + 1 if isinstance(node, _CONTROL) else level
    return max([here, *(_depth(child, here) for child in ast.iter_child_nodes(node))])


def check_nest001(tree: ast.Module) -> list[str]:
    """Control flow nested three levels deep inside a function."""
    messages = []
    for node in ast.walk(tree):
        if isinstance(node, _FUNCTIONS):
            deepest = max((_depth(child) for child in ast.iter_child_nodes(node)), default=0)
            if deepest >= 3:
                messages.append(f"line {node.lineno}: function {node.name}() nests control flow"
                                f" {deepest} levels deep: extract a method or use guard clauses")
    return messages


CHECKS = {
    "py003": check_py003,
    "py005": check_py005,
    "py006": check_py006,
    "py007": check_py007,
    "warn_py001": check_warn_py001,
    "sec002": check_sec002,
    "sec003": check_sec003,
    "py002": check_py002,
    "god001": check_god001,
    "nest001": check_nest001,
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
        print(f"line 0: Python source cannot be read: {_read_failure(error)}")
        return 4
    return 0


def _read_failure(error: Exception) -> str:
    detail = getattr(error, "strerror", None) or str(error)
    return " ".join(detail.splitlines())


def _print_checks(tree: ast.Module | None) -> None:
    """Every AST check's findings, each line prefixed with its rule; none when the file did not parse."""
    for check_name, check in CHECKS.items() if tree is not None else ():
        rule = check_name.upper().replace("_", "-")
        for message in check(tree):
            print(f"{rule}|{message}")


def _short_names_in(path: str) -> list:
    """PY001's findings, none when the file cannot be tokenised."""
    try:
        with open(path, encoding="utf-8", errors="ignore") as handle:
            return list(short_names(handle.read()))
    except (tokenize.TokenError, IndentationError, SyntaxError):
        return []


def _parses(path: str) -> bool:
    """True when the file parses. When it does not, PY008's line is printed."""
    with contextlib.redirect_stdout(io.StringIO()) as verdict:
        status = check_syntax(path)
    if status != 0:
        print(f"PY008|{verdict.getvalue().strip()}")
    return status == 0


def run_pack(path: str) -> int:
    """Every Python rule in one interpreter start (#155): PY008 first, and on a
    file that does not parse, PY008 alone, as the validator did with two
    processes. Then PY001 from python_names and every AST check, each line
    prefixed with its rule."""
    if not _parses(path):
        return 0
    tree = _parse(path)
    if tree is None:
        return 0
    for line_number, name in _short_names_in(path):
        print(f"PY001|line {line_number}: name '{name}' is one or two characters"
              " - use a descriptive name")
    _print_checks(tree)
    return 0


def _usage(program: str) -> int:
    print(f"usage: {program} <syntax|pack|all|{'|'.join(CHECKS)}> <file>", file=sys.stderr)
    return 2


def _run_all(path: str) -> int:
    _print_checks(_parse(path))
    return 0


def _run_one(check: str, path: str) -> int:
    tree = _parse(path)
    if tree is None:
        return 0
    for message in CHECKS[check](tree):
        print(message)
    return 0


MODES = {"syntax": check_syntax, "pack": run_pack, "all": _run_all}


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        return _usage(argv[0])
    if argv[1] in MODES:
        return MODES[argv[1]](argv[2])
    if argv[1] not in CHECKS:
        return _usage(argv[0])
    return _run_one(argv[1], argv[2])


if __name__ == "__main__":
    sys.exit(main(sys.argv))
