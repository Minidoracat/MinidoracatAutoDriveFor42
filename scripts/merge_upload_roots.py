"""42.23 雙根上傳資料的離線合併：舊 0.41.0 在 42.23 跑過後，候選伺服器以 index-source 停寫，照這裡合併才恢復。

    python scripts/merge_upload_roots.py <舊根 Uploads> <私根 Uploads> <輸出目錄>
    python scripts/merge_upload_roots.py --self-test

舊根＝<cache>/Lua/MinidoracatAutoDrive/Uploads，私根＝<cache>/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Uploads。
兩根都只讀；輸出目錄必須不存在。停服、兩根先整包備份後再跑，照輸出的 MERGE.txt 把檔案複製進私根，storage-state.txt 最後複製。
結束碼：0＝輸出完成或不必合併、2＝衝突（只寫 MERGE.txt，要人工裁定）、1＝用法或讀檔錯誤。

為什麼只合併 summary：舊碼在 42.23 第一次開機就把完整索引 compact 進私根（之後的列都追加在私根），片段缺私檔時伺服器
自己會讀舊根；只有舊根最後一個 S 指的 summary-N 被第一次追加遮住（appender 不複製舊根內容）。其他 summary-N
兩根都有＝舊碼輪替時整檔覆寫過，舊根那份是上一輪、0.41.0 本來就會丟掉，留在 Lua/ 與備份。
"""
import contextlib
import io
import os
import re
import shutil
import sys
import tempfile

HEADER = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive"
SUM_FILES = 8
SUM_FILE_MAX = 1048576
SUM_LINE = re.compile(r'^\{"srv":(\d+),"u":("(?:[^"\\]|\\.)*"),')


def units(s):
    """伺服器的長度＝Kahlua #＝UTF-16 單位。"""
    return len(s.encode("utf-16-le")) // 2


def read_lines(path):
    """整檔要以 LF 結尾；回傳列（不含 LF），檔案不存在回 None。"""
    if not os.path.lexists(path):
        return None
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text and not text.endswith("\n"):
        raise ValueError(f"{path}：最後一列沒有 LF（寫入未完成？）")
    return text.split("\n")[:-1] if text else []


def read_index(path):
    """回傳 (C 列 id→整列, 最後 S)；檔案不存在回 None。"""
    lines = read_lines(path)
    if lines is None:
        return None
    if not lines or lines[0] != HEADER:
        raise ValueError(f"{path}：檔頭不符")
    rows, last_s = {}, None
    for line in lines[1:]:
        t = line.split("\t")
        if t[0] == "C" and len(t) == 15:
            rows[t[1]] = line
        elif t[0] == "S" and len(t) == 2 and t[1].isdigit() and 1 <= int(t[1]) <= SUM_FILES:
            last_s = int(t[1])
        elif not (t[0] == "X" and len(t) == 3):
            raise ValueError(f"{path}：無法辨識的列 {line[:80]!r}")
    if last_s is None:
        raise ValueError(f"{path}：沒有 S 列")
    return rows, last_s


def read_summary(path):
    lines = read_lines(path)
    if lines is None:
        return None
    out = []
    for line in lines:
        m = SUM_LINE.match(line)
        if not m or '","t":"sum"' not in line or not line.endswith("}"):
            raise ValueError(f"{path}：不是伺服器寫的摘要列 {line[:80]!r}")
        out.append((int(m.group(1)), m.group(2), line))
    return out


def merge_summary(old, new):
    """舊根全文接私根（舊根都在 42.23 第一次開機前，串接就是時間順序；同一根內原樣保留，同毫秒多列是正常的）。
    私根某列與舊根同 (srv, u)：內容相同＝重放，只留舊根那列；不同＝衝突。回 (列, 去重數, 衝突)。"""
    by_key = {}
    for srv, user, line in old:
        by_key.setdefault((srv, user), set()).add(line)
    merged, dups, conflicts = [line for _, _, line in old], 0, []
    for srv, user, line in new:
        seen = by_key.get((srv, user))
        if seen is None:
            merged.append(line)
        elif line in seen:
            dups += 1
        else:
            conflicts.append(f"srv={srv} u={user}：舊根 {sorted(seen)[0][:120]!r} ≠ 私根 {line[:120]!r}")
    return merged, dups, conflicts


def plan(old_root, new_root):
    """回 (要寫的檔 名→內容, 報告列, 衝突列)。不寫任何檔。"""
    writes, notes, conflicts = {}, [], []
    for root, label in ((old_root, "舊根"), (new_root, "私根")):
        state = os.path.join(root, "storage-state.txt")
        if os.path.lexists(state):
            with open(state, "rb") as fh:
                body = fh.read()
            if body != b"ready\n":
                conflicts.append(f"{label} storage-state.txt＝{body[:20]!r}：有未完成的轉換，先查原因，不合併")
            elif label == "私根":
                notes.append("私根已有 ready：候選不會因雙根停寫，不必合併")
                return writes, notes, conflicts
    if conflicts:
        return writes, notes, conflicts
    old_idx = read_index(os.path.join(old_root, "index.txt"))
    new_idx = read_index(os.path.join(new_root, "index.txt"))
    new_sums = [n for n in range(1, SUM_FILES + 1) if os.path.lexists(os.path.join(new_root, f"summary-{n}.log"))]
    if new_idx is None:
        if new_sums:
            conflicts.append(f"私根沒有 index.txt 卻有 summary {new_sums}：不是舊碼留下的狀態，要人工查")
        else:
            notes.append("私根沒有 index.txt：候選開機會自己從舊根搬移，不必合併")
        return writes, notes, conflicts
    new_rows, s_cur = new_idx
    if old_idx is None:
        old_sums = [n for n in range(1, SUM_FILES + 1) if os.path.lexists(os.path.join(old_root, f"summary-{n}.log"))]
        if old_sums:
            conflicts.append(f"舊根沒有 index.txt 卻有 summary {old_sums}：不是舊碼留下的狀態，要人工查")
        else:
            notes.append("舊根沒有 index.txt：私根就是全部，只需寫 ready")
        s0 = None
    else:
        old_rows, s0 = old_idx
        for cid in sorted(old_rows.keys() & new_rows.keys()):
            if old_rows[cid] != new_rows[cid]:
                conflicts.append(f"index 同一片段 {cid} 兩根欄位不同")
        gone = len(old_rows.keys() - new_rows.keys())
        notes.append(f"index：私根 {len(new_rows)} 列、舊根 {len(old_rows)} 列，舊根獨有 {gone} 列（含被覆蓋或淘汰的槽，留在 Lua/ 與備份）")
    for n in range(1, SUM_FILES + 1):
        name = f"summary-{n}.log"
        old = read_summary(os.path.join(old_root, name))
        new = read_summary(os.path.join(new_root, name))
        if old is None:
            continue
        if new is None:
            if n == s_cur:  # 目前檔只在舊根：候選有 ready 時會以 summary-legacy-only 停寫
                writes[name] = "".join(line + "\n" for _, _, line in old)
                notes.append(f"{name}：只在舊根且是目前檔，複製到私根（{len(old)} 列）")
            continue
        if n != s0:
            span = f"srv {old[0][0]}..{old[-1][0]}" if old else "空檔"
            notes.append(f"{name}：私根是舊碼輪替後重寫的；舊根那份（{len(old)} 列，{span}）是上一輪，留在 Lua/ 與備份")
            continue
        lines, dups, bad = merge_summary(old, new)
        conflicts.extend(f"{name} {c}" for c in bad)
        size = sum(units(line) + 1 for line in lines)
        if size > SUM_FILE_MAX:
            conflicts.append(f"{name}：合併後 {size} 單位超過 {SUM_FILE_MAX}，要人工決定留哪些列")
        writes[name] = "\n".join(lines) + "\n" if lines else ""
        notes.append(f"{name}：舊根 {len(old)} 列＋私根 {len(new)} 列，重放去重 {dups} 列，合併 {len(lines)} 列")
    # 寫 ready 之前照候選 load() 的判法看目前檔，否則開服仍會停寫。
    cur = f"summary-{s_cur}.log"
    cur_text = writes.get(cur)
    if cur_text is None:
        cur_lines = read_lines(os.path.join(new_root, cur))  # 只在舊根的目前檔已在 writes
        cur_text = None if cur_lines is None else "".join(line + "\n" for line in cur_lines)
    if cur_text is None and s_cur != 1:
        conflicts.append(f"{cur}（私根 S 指的目前檔）兩根都沒有：候選會以 summary-missing 停寫，要先找回來源")
    elif cur_text == "":
        conflicts.append(f"{cur}（目前檔）是空檔：候選會以 summary-invalid 停寫，要人工處理")
    if not conflicts:
        writes["storage-state.txt"] = "ready\n"
    return writes, notes, conflicts


def run(old_root, new_root, out):
    if os.path.lexists(out):
        print(f"{out} 已存在：換一個新目錄，避免混到上一次的輸出", file=sys.stderr)
        return 1
    try:
        writes, notes, conflicts = plan(old_root, new_root)
    except (OSError, ValueError) as e:
        print(f"讀檔失敗：{e}", file=sys.stderr)
        return 1
    os.makedirs(out)
    report = ["# 42.23 雙根上傳合併", f"舊根：{old_root}", f"私根：{new_root}", ""] + [f"- {n}" for n in notes]
    if conflicts:
        report += ["", "## 衝突（沒有輸出任何要複製的檔，候選會維持停寫）"] + [f"- {c}" for c in conflicts]
    else:
        for name, text in writes.items():
            with open(os.path.join(out, name), "w", encoding="utf-8", newline="") as fh:
                fh.write(text)
        copies = [n for n in writes if n != "storage-state.txt"]
        if copies or "storage-state.txt" in writes:
            report += ["", "## 複製步驟（停服中）", "1. 兩根整包備份並記 sha256。"]
            report += [f"{i}. 複製 {n} 到私根 Uploads/（覆蓋）。" for i, n in enumerate(copies, 2)]
            report += [f"{len(copies) + 2}. 最後複製 storage-state.txt。",
                       f"{len(copies) + 3}. 開服後 console 不得出現 `upload storage paused`；再用取件工具取一次核對。"]
    with open(os.path.join(out, "MERGE.txt"), "w", encoding="utf-8", newline="") as fh:
        fh.write("\n".join(report) + "\n")
    print("\n".join(report))
    return 2 if conflicts else 0


def self_test():
    def row(cid, slot, ts, drive):
        return "\t".join(["C", cid, str(ts), "Synth", str(slot), "23", "stuck", "2", "", "1209e", "Base.Car", "10", "20", "Synth", str(drive)])

    def s(srv, drive, extra=""):
        return '{"srv":%d,"u":"Synth","t":"sum","drive":%d%s}' % (srv, drive, extra)

    def tree(base, files):
        for name, text in files.items():
            path = os.path.join(base, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(text)

    def case(old_files, new_files):
        tmp = tempfile.mkdtemp(prefix="mdad-merge-")
        old, new, out = (os.path.join(tmp, d) for d in ("old", "new", "out"))
        tree(old, old_files)
        tree(new, new_files)
        before = {p: open(p, "rb").read() for d in (old, new) for p in _walk(d)}
        with contextlib.redirect_stdout(io.StringIO()):
            rc = run(old, new, out)
        assert before == {p: open(p, "rb").read() for d in (old, new) for p in _walk(d)}, "inputs must stay byte-identical"
        got = {n: open(os.path.join(out, n), encoding="utf-8", newline="").read() for n in os.listdir(out)}
        shutil.rmtree(tmp)
        return rc, got

    idx_old = "\n".join([HEADER, row("Synth/clip-01.log@100", 1, 100, 1), row("Synth/clip-02.log@200", 2, 200, 2), "S\t2"]) + "\n"
    idx_new = "\n".join([HEADER, row("Synth/clip-01.log@100", 1, 100, 1), row("Synth/clip-02.log@200", 2, 200, 2), "S\t2",
                         row("Synth/clip-01.log@500", 1, 500, 5)]) + "\n"
    old = {"index.txt": idx_old, "summary-1.log": s(50, 0) + "\n", "summary-2.log": s(100, 1) + "\n" + s(200, 2) + "\n"}
    new = {"index.txt": idx_new, "summary-2.log": s(300, 3) + "\n" + s(400, 4) + "\n"}

    rc, got = case(old, new)  # 無交集：舊根接私根、寫 ready
    assert rc == 0 and got["storage-state.txt"] == "ready\n", got
    assert [int(x) for x in re.findall(r'"drive":(\d+)', got["summary-2.log"])] == [1, 2, 3, 4], got["summary-2.log"]
    assert "summary-1.log" not in got, "non-current legacy-only summary stays in Lua/"

    same_ms = dict(old, **{"summary-2.log": s(100, 1) + "\n" + s(100, 2) + "\n"})  # 同一毫秒兩則摘要：同根內不算衝突
    rc, got = case(same_ms, new)
    assert rc == 0 and [int(x) for x in re.findall(r'"drive":(\d+)', got["summary-2.log"])] == [1, 2, 3, 4], got

    rc, got = case(old, dict(new, **{"summary-2.log": s(200, 2) + "\n" + s(300, 3) + "\n"}))  # 同 srv 同內容重放
    assert rc == 0 and got["summary-2.log"].count('"srv":200,') == 1, got["summary-2.log"]
    assert "重放去重 1 列" in got["MERGE.txt"], got["MERGE.txt"]

    rc, got = case(old, dict(new, **{"summary-2.log": s(200, 2, ',"x":1') + "\n"}))  # 同鍵異內容
    assert rc == 2 and set(got) == {"MERGE.txt"} and "srv=200" in got["MERGE.txt"], got

    bad_idx = idx_new.replace(row("Synth/clip-02.log@200", 2, 200, 2), row("Synth/clip-02.log@200", 2, 200, 9))
    rc, got = case(old, dict(new, **{"index.txt": bad_idx}))  # index 同 id 異欄位
    assert rc == 2 and set(got) == {"MERGE.txt"} and "clip-02.log@200" in got["MERGE.txt"], got

    rot_idx = idx_new + "S\t3\n"  # 舊碼在 42.23 輪替到 3：私根 summary-3 是重寫的，舊根那份是上一輪
    rc, got = case(dict(old, **{"summary-3.log": s(10, 7) + "\n"}),
                   dict(new, **{"index.txt": rot_idx, "summary-3.log": s(450, 8) + "\n"}))
    assert rc == 0 and "summary-3.log" not in got and "上一輪" in got["MERGE.txt"], got
    assert [int(x) for x in re.findall(r'"drive":(\d+)', got["summary-2.log"])] == [1, 2, 3, 4], got

    rc, got = case(old, {"index.txt": idx_new})  # 目前檔只在舊根：複製
    assert rc == 0 and got["summary-2.log"] == old["summary-2.log"], got
    rc, got = case(dict(old, **{"summary-2.log": ""}), {"index.txt": idx_new})  # 目前檔只在舊根且是空檔
    assert rc == 2 and set(got) == {"MERGE.txt"} and "summary-invalid" in got["MERGE.txt"], got
    rc, got = case(old, {"index.txt": idx_new + "S\t3\n"})  # 目前檔 3 兩根都沒有
    assert rc == 2 and set(got) == {"MERGE.txt"} and "summary-missing" in got["MERGE.txt"], got
    rc, got = case({"summary-1.log": s(50, 0) + "\n"}, new)  # 舊根缺 index 卻有摘要
    assert rc == 2 and set(got) == {"MERGE.txt"} and "舊根沒有 index.txt" in got["MERGE.txt"], got
    rc, got = case({}, {"index.txt": idx_new})  # 只有私根、目前檔 2 不在：候選本來就會停，不能寫 ready
    assert rc == 2 and "summary-missing" in got["MERGE.txt"], got

    rc, got = case(old, dict(new, **{"storage-state.txt": "pending\n"}))
    assert rc == 2 and set(got) == {"MERGE.txt"}, got
    rc, got = case(old, dict(new, **{"storage-state.txt": "ready\n"}))
    assert rc == 0 and set(got) == {"MERGE.txt"}, got
    rc, got = case(old, {})
    assert rc == 0 and set(got) == {"MERGE.txt"} and "自己從舊根搬移" in got["MERGE.txt"], got

    big = "".join(s(1000 + i, 9, ',"pad":"' + "x" * 1000 + '"') + "\n" for i in range(1100))
    rc, got = case(old, dict(new, **{"summary-2.log": big}))
    assert rc == 2 and "超過" in got["MERGE.txt"], got["MERGE.txt"]
    print("merge_upload_roots self-test: 15 cases OK")
    return 0


def _walk(d):
    for base, _, files in os.walk(d):
        for f in files:
            yield os.path.join(base, f)


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if len(sys.argv) != 4:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    sys.exit(run(*sys.argv[1:]))
