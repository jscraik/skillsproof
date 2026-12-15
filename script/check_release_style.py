"""Check size, control flow and dependencies in the SkillsProof release checker."""
import ast


CALLABLES = (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)
SCOPE_BOUNDARIES = (*CALLABLES, ast.ClassDef)
CONTROLS = (
    ast.If, ast.For, ast.AsyncFor, ast.While, ast.With, ast.AsyncWith, ast.Try,
    *tuple(getattr(ast, name) for name in ("TryStar", "Match") if hasattr(ast, name)),
)
DECISIONS = (ast.If, ast.For, ast.AsyncFor, ast.While, ast.IfExp, ast.ExceptHandler)
RELEASE_IMPORTS = {"argparse", "os", "pathlib", "stat", "subprocess", "sys"}


def scope_nodes(children, depth=0, parent=None):
    for node in children:
        if isinstance(node, SCOPE_BOUNDARIES):
            continue
        level = depth + int(isinstance(node, CONTROLS) and not is_elif(parent, node))
        yield node, level
        yield from scope_nodes(ast.iter_child_nodes(node), level, node)


def is_elif(parent, node):
    return (
        isinstance(parent, ast.If)
        and isinstance(node, ast.If)
        and node in parent.orelse
        and node.col_offset == parent.col_offset
    )


def decision_cost(node):
    if isinstance(node, DECISIONS):
        return 1
    if isinstance(node, ast.BoolOp):
        return len(node.values) - 1
    if isinstance(node, ast.comprehension):
        return 1 + len(node.ifs)
    if type(node).__name__ == "match_case":
        return match_case_cost(node)
    return 0


def match_case_cost(node):
    wildcard = type(node.pattern).__name__ == "MatchAs" and node.pattern.pattern is None
    if wildcard and node.guard is None:
        return 0
    return 1 + int(node.guard is not None)


def callable_findings(node):
    body = (node.body,) if isinstance(node, ast.Lambda) else node.body
    span = node.end_lineno - node.lineno + 1
    depth = 0
    decisions = 1
    for child, level in scope_nodes(body):
        depth = max(depth, level)
        decisions += decision_cost(child)
    for name, value, limit in (
        ("function lines", span, 15), ("nesting", depth, 3), ("decision complexity", decisions, 5)
    ):
        if value > limit:
            yield node.lineno, f"{name} is {value}, maximum is {limit}"


def import_names(node):
    if isinstance(node, ast.Import):
        return [alias.name for alias in node.names]
    if isinstance(node, ast.ImportFrom):
        return [("." * node.level) + (node.module or "")]
    return []


def dependency_findings(tree):
    for node in ast.walk(tree):
        for name in import_names(node):
            if name not in RELEASE_IMPORTS:
                yield node.lineno, f"dependency outside the release checker boundary: {name}"


def file_findings(source):
    lines = source.count("\n") + int(bool(source) and not source.endswith("\n"))
    if lines > 500:
        yield 501, f"file lines is {lines}, maximum is 500"


def check_source(source, *, release_checker=False):
    tree = ast.parse(source)
    findings = list(file_findings(source))
    for node in ast.walk(tree):
        if isinstance(node, CALLABLES):
            findings.extend(callable_findings(node))
    if release_checker:
        findings.extend(dependency_findings(tree))
    return sorted(findings)
