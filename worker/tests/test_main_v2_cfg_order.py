"""Regression test for a use-before-assignment bug in worker ``main()``.

Bug: ``v2_cfg = _read_vlm_v2_config()`` was assigned far down in ``main()``
(~line 4786) but first *read* ~285 lines earlier (~line 4501). Because
``v2_cfg`` is assigned somewhere in ``main()`` it is a function-local, so the
earlier read raised ``UnboundLocalError`` at worker startup.

This test enforces the invariant — within ``main()``, ``v2_cfg``'s first
binding must precede its first read by source line number — using static AST
analysis so it does not need to execute the (very large) ``main()`` function.
"""

import ast
import importlib.util


def _main_source() -> str:
    spec = importlib.util.find_spec("clipir_worker.main")
    assert spec and spec.origin, "could not locate clipir_worker.main"
    with open(spec.origin, "r", encoding="utf-8") as fh:
        return fh.read()


def _find_main_func(tree: ast.Module) -> ast.FunctionDef:
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == "main":
            return node
    raise AssertionError("module-level main() not found in main.py")


def test_v2_cfg_bound_before_first_use():
    main_func = _find_main_func(ast.parse(_main_source()))

    store_lines: list[int] = []
    load_lines: list[int] = []
    for node in ast.walk(main_func):
        if isinstance(node, ast.Name) and node.id == "v2_cfg":
            if isinstance(node.ctx, ast.Store):
                store_lines.append(node.lineno)
            elif isinstance(node.ctx, ast.Load):
                load_lines.append(node.lineno)

    assert store_lines, "expected v2_cfg to be assigned somewhere in main()"
    assert load_lines, "expected v2_cfg to be read somewhere in main()"
    assert min(store_lines) <= min(load_lines), (
        f"v2_cfg is first read at line {min(load_lines)} but first bound at "
        f"line {min(store_lines)} — use-before-assignment (UnboundLocalError)"
    )
