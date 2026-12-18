#!/usr/bin/env python3

# Licensed to the Apache Software Foundation (ASF) under one
# or more contributor license agreements.  See the NOTICE file
# distributed with this work for additional information
# regarding copyright ownership.  The ASF licenses this file
# to you under the Apache License, Version 2.0 (the
# "License"); you may not use this file except in compliance
# with the License.  You may obtain a copy of the License at
#
#   http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing,
# software distributed under the License is distributed on an
# "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
# KIND, either express or implied.  See the License for the
# specific language governing permissions and limitations
# under the License.

"""Compares the evaluation results of two training runs of ud-train.sh.

Takes two ZIPs with eval and training logs (opennlp-training-eval-logs-*.zip) or two directories with
*.eval files, and prints a delta matrix per language and model type: better, worse, unchanged, new and
removed. The score is the accuracy for POS and lemmatizer models, and the F-measure for tokenizer and
sentence models.

Usage: eval-diff.py OLD NEW [--threshold 0.001] [--markdown]
"""

import argparse
import pathlib
import re
import sys
import zipfile

MODEL_TYPES = ["tokens", "sentence", "pos", "lemmas"]
# opennlp-<lang>-ud-<treebank>-<type>-<model version>-<opennlp version>.eval
NAME = re.compile(r"^opennlp-(?P<lang>[a-z]+)-ud-(?P<treebank>.+)-(?P<type>" + "|".join(MODEL_TYPES)
                  + r")-[^-]+-[^-]+\.eval$")
SCORE = re.compile(r"^(Accuracy|F-Measure):\s*(-?[0-9.]+(?:[eE]-?[0-9]+)?)\s*$", re.MULTILINE)


def read_evals(source):
    """Returns {(lang, type): (treebank, score or None)} for all *.eval files of a ZIP or directory."""
    path = pathlib.Path(source)
    if path.is_dir():
        files = {p.name: p.read_text(encoding="utf-8", errors="replace") for p in path.glob("*.eval")}
    elif zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as zf:
            files = {pathlib.PurePosixPath(n).name: zf.read(n).decode("utf-8", errors="replace")
                     for n in zf.namelist() if n.endswith(".eval")}
    else:
        sys.exit(f"{source}: neither a ZIP nor a directory")

    results = {}
    for name, text in files.items():
        match = NAME.match(name)
        if not match:
            print(f"Skipping {name}: unexpected file name", file=sys.stderr)
            continue
        scores = SCORE.findall(text)
        # None if the evaluation did not finish; -1 is the F-measure of a model that found nothing
        score = float(scores[-1][1]) if scores else None
        results[(match["lang"], match["type"])] = (match["treebank"], score)
    return results


def compare(old, new, threshold):
    """Returns {(lang, type): (status, old score, new score, note)}."""
    rows = {}
    for key in sorted(old.keys() | new.keys()):
        if key not in new:
            rows[key] = ("removed", old[key][1], None, "")
            continue
        if key not in old:
            rows[key] = ("new", None, new[key][1], "")
            continue
        (old_tb, old_score), (new_tb, new_score) = old[key], new[key]
        note = f"treebank {old_tb} -> {new_tb}" if old_tb != new_tb else ""
        if old_score is None or new_score is None:
            status = "failed" if new_score is None else "fixed"
        elif new_score - old_score > threshold:
            status = "better"
        elif old_score - new_score > threshold:
            status = "worse"
        else:
            status = "unchanged"
        rows[key] = (status, old_score, new_score, note)
    return rows


def cell(row):
    status, old, new, _ = row
    if status == "new":
        return f"new {new:.4f}" if new is not None else "new (failed)"
    if status == "removed":
        return "removed"
    if status in ("failed", "fixed"):
        return status
    if status == "unchanged":
        return "="
    return f"{status} {new - old:+.4f}"


def print_matrix(rows, markdown):
    langs = sorted({lang for lang, _ in rows})
    header = ["lang"] + MODEL_TYPES
    table = [[lang] + [cell(rows[(lang, t)]) if (lang, t) in rows else "" for t in MODEL_TYPES]
             for lang in langs]
    if markdown:
        print("| " + " | ".join(header) + " |")
        print("|" + "---|" * len(header))
        for line in table:
            print("| " + " | ".join(line) + " |")
    else:
        widths = [max(len(r[i]) for r in [header] + table) for i in range(len(header))]
        for line in [header] + table:
            print("  ".join(c.ljust(w) for c, w in zip(line, widths)).rstrip())


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("old", help="ZIP or directory of the earlier run")
    parser.add_argument("new", help="ZIP or directory of the later run")
    parser.add_argument("--threshold", type=float, default=0.001,
                        help="smallest change that counts as better or worse (default: 0.001)")
    parser.add_argument("--markdown", action="store_true", help="print Markdown tables")
    args = parser.parse_args()

    rows = compare(read_evals(args.old), read_evals(args.new), args.threshold)
    print_matrix(rows, args.markdown)

    print()
    counts = {}
    for status, *_ in rows.values():
        counts[status] = counts.get(status, 0) + 1
    order = ["better", "worse", "unchanged", "new", "removed", "failed", "fixed"]
    print(", ".join(f"{status}: {counts[status]}" for status in order if status in counts))

    notes = [(key, row) for key, row in rows.items() if row[0] in ("worse", "failed") or row[3]]
    if notes:
        print()
        print("Details:" if not args.markdown else "**Details**")
        for (lang, model_type), (status, old, new, note) in notes:
            scores = f"{old:.4f} -> {new:.4f}" if status != "failed" else f"{old:.4f} -> no result"
            extra = f" ({note})" if note else ""
            print(f"{'- ' if args.markdown else '  '}{lang} {model_type}: {status}, {scores}{extra}")


if __name__ == "__main__":
    main()
