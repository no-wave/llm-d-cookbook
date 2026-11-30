"""장별 실습 노트북을 셀 목록(YAML)에서 만들고 nbclient 로 전 셀을 실행해 출력까지 저장한다.

사용: python make_nb.py code/nb/01.yaml
YAML: {file: notebooks/NN_Title.ipynb, cwd: <작업 폴더>, timeout: 초, cells: [{md: ...} | {code: ...}]}
"""
import os, sys, yaml, nbformat
from nbclient import NotebookClient

spec = yaml.safe_load(open(sys.argv[1]))
book = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
nb = nbformat.v4.new_notebook()
nb.metadata["kernelspec"] = {"name": "python3", "display_name": "Python 3", "language": "python"}
for c in spec["cells"]:
    if "md" in c:
        nb.cells.append(nbformat.v4.new_markdown_cell(c["md"].strip()))
    else:
        nb.cells.append(nbformat.v4.new_code_cell(c["code"].strip()))

# ── 실행 (PATH 에 클라이언트 도구를 넣는다)
os.environ["PATH"] = os.path.expanduser("~/.local/bin") + ":" + os.environ["PATH"]
cwd = os.path.join(book, spec.get("cwd", "."))
NotebookClient(nb, timeout=spec.get("timeout", 1800), kernel_name="python3",
               resources={"metadata": {"path": cwd}}).execute()
out = os.path.join(book, spec["file"])
os.makedirs(os.path.dirname(out), exist_ok=True)
nbformat.write(nb, out)
print("wrote", out, len(nb.cells), "cells")
