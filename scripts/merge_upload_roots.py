"""42.23 雙根上傳資料的離線合併：舊 0.41.0 在 42.23 跑過後，候選伺服器以 index-source 停寫，照這裡合併才恢復。

    python scripts/merge_upload_roots.py <舊根 Uploads> <私根 Uploads> <輸出目錄>
    python scripts/merge_upload_roots.py --self-test

舊根＝<cache>/Lua/MinidoracatAutoDrive/Uploads，私根＝<cache>/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Uploads。
兩根都只讀；輸出目錄必須不存在。停服、兩根先整包備份後再跑，照輸出的 MERGE.txt 把檔案複製進私根，storage-state.txt 最後複製。
結束碼：0＝輸出完成或不必合併、2＝衝突（只寫 MERGE.txt，要人工裁定）、1＝用法、路徑或讀檔錯誤（含 index 不合伺服器規則）。
候選只在第一筆有效上傳時檢查（不是開機），所以驗收要實際收一趟。

為什麼只合併 summary：舊碼在 42.23 第一次開機就把完整索引 compact 進私根（之後的列都追加在私根），片段缺私檔時伺服器
自己會讀舊根；只有舊根最後一個 S 指的 summary-N 被第一次追加遮住（appender 不複製舊根內容）。其他 summary-N
兩根都有＝舊碼輪替時整檔覆寫過，舊根那份是上一輪、0.41.0 本來就會丟掉，留在 Lua/ 與備份。
"""
import contextlib
import io
import math
import os
import re
import shutil
import sys
import tempfile

HEADER = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive"
SUM_FILES = 8
SUM_FILE_MAX = 1048576
SLOTS = 32
CLIP_MAX = 1000000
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
    if "\r" in text:  # 伺服器的 readLine 在 CR 也切行，CRLF 或裸 CR 都會讓它讀到別的列
        raise ValueError(f"{path}：含 CR，伺服器讀到的列會和這裡不同")
    return text.split("\n")[:-1] if text else []


INT = re.compile(r"^[0-9]+$")
BAD_FOLDER = re.compile(r'[\x00-\x1f/\\:*?"<>|]')


def int_in(s, lo, hi):
    return bool(INT.match(s)) and lo <= int(s) <= hi


def read_index(path):
    """照伺服器 replay() 的規則驗每一列（比它嚴不比它鬆）；回傳 (C 列 id→整列, 最後 S)，檔案不存在回 None。"""
    lines = read_lines(path)
    if lines is None:
        return None
    if not lines or lines[0] != HEADER:
        raise ValueError(f"{path}：檔頭不符")
    rows, last_s = {}, None
    for no, line in enumerate(lines[1:], 2):
        t = line.split("\t")
        if t[0] == "C" and len(t) == 15:
            folder = t[3]
            ok = (int_in(t[4], 1, SLOTS) and int_in(t[5], 1, CLIP_MAX) and int_in(t[7], 1, 9)
                  and re.match(r"^-?[0-9]+(\.[0-9]+)?$", t[2]) and math.isfinite(float(t[2]))
                  and folder and not BAD_FOLDER.search(folder)
                  and ".." not in folder and not re.match(r"^[.\s]", folder))
            if not ok:
                raise ValueError(f"{path}:{no}：C 列欄位不合伺服器規則 {line[:80]!r}")
            rows[t[1]] = line
        elif t[0] == "X" and len(t) == 3:
            if not int_in(t[2], 1, SLOTS):
                raise ValueError(f"{path}:{no}：X 列槽號不合 {line[:80]!r}")
        elif t[0] == "S" and len(t) == 2 and int_in(t[1], 1, SUM_FILES):
            last_s = int(t[1])
        else:
            raise ValueError(f"{path}:{no}：無法辨識的列 {line[:80]!r}")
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


def check_current(root, s, label, text=None):
    """候選 load() 對目前摘要檔的判法；text 給了就驗它（要複製進去的內容），否則讀 root 那份。回衝突列。"""
    name = f"summary-{s}.log"
    if text is None:
        rows = read_summary(os.path.join(root, name))
        text = None if rows is None else "".join(line + "\n" for _, _, line in rows)
    if text is None:
        return [f"{label} {name}（S 指的目前檔）不存在：候選會以 summary-missing 停寫，要先找回來源"] if s != 1 else []
    if text == "":
        return [f"{label} {name}（目前檔）是空檔：候選會以 summary-invalid 停寫，要人工處理"]
    if units(text) > SUM_FILE_MAX:
        return [f"{label} {name}（目前檔）{units(text)} 單位超過 {SUM_FILE_MAX}：候選會以 summary-invalid 停寫，要人工決定留哪些列"]
    return []


def plan(old_root, new_root):
    """回 (要寫的檔 名→內容, 報告列, 衝突列)。不寫任何檔。判斷順序照候選 MDAD_UploadServer.lua load()。"""
    writes, notes, conflicts = {}, [], []

    def state(root):
        path = os.path.join(root, "storage-state.txt")
        if not os.path.lexists(path):
            return None
        with open(path, "rb") as fh:
            return fh.read()

    def sums(root):
        return [n for n in range(1, SUM_FILES + 1) if os.path.lexists(os.path.join(root, f"summary-{n}.log"))]

    new_state = state(new_root)
    new_idx = read_index(os.path.join(new_root, "index.txt"))
    if new_state is not None:  # 私根有狀態檔就只看私根（被遮住的舊檔壞了也不影響候選，不讀）
        if new_state != b"ready\n":
            conflicts.append(f"私根 storage-state.txt＝{new_state[:20]!r}：有未完成的轉換，先查原因，不合併")
        elif new_idx is None:
            conflicts.append("私根已 ready 卻沒有 index.txt：候選會以 index-not-current 停寫，要人工查")
        else:
            cur = f"summary-{new_idx[1]}.log"
            old_cur = None if os.path.lexists(os.path.join(new_root, cur)) else read_summary(os.path.join(old_root, cur))
            if old_cur is not None:
                # 已 ready 但目前檔只在舊根：候選會以 summary-legacy-only 停寫，照樣複製過去
                writes[cur] = "".join(line + "\n" for _, _, line in old_cur)
                notes.append(f"私根已有 ready，但 {cur}（目前檔）只在舊根：複製到私根（{len(old_cur)} 列），不必再寫 storage-state.txt")
            conflicts.extend(check_current(new_root, new_idx[1], "私根", writes.get(cur)))
            if not conflicts and not writes:
                notes.append("私根已有 ready：候選不會因雙根停寫，不必合併")
        return writes, notes, conflicts
    old_idx = read_index(os.path.join(old_root, "index.txt"))
    old_state = state(old_root)
    if old_state is not None and old_state != b"ready\n":
        conflicts.append(f"舊根 storage-state.txt＝{old_state[:20]!r}：有未完成的轉換，先查原因，不合併")
        return writes, notes, conflicts
    if old_state is not None and old_idx is None:
        conflicts.append("舊根有 ready 卻沒有 index.txt：候選會以 index-legacy-missing 停寫，舊片段歸屬要人工查")
        return writes, notes, conflicts
    if old_idx is None and sums(old_root):
        conflicts.append(f"舊根沒有 index.txt 卻有 summary {sums(old_root)}：不是舊碼留下的狀態，要人工查")
        return writes, notes, conflicts
    if new_idx is None:
        if sums(new_root):
            conflicts.append(f"私根沒有 index.txt 卻有 summary {sums(new_root)}：不是舊碼留下的狀態，要人工查")
        elif old_idx is not None:
            conflicts.extend(check_current(old_root, old_idx[1], "舊根"))
            if not conflicts:
                notes.append("私根沒有 index.txt：候選第一次收件時會自己從舊根搬移，不必合併")
        else:
            notes.append("兩根都沒有 index.txt：候選當新服，不必合併")
        return writes, notes, conflicts
    new_rows, s_cur = new_idx
    if old_idx is None:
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
        writes[name] = "".join(line + "\n" for line in lines)
        notes.append(f"{name}：舊根 {len(old)} 列＋私根 {len(new)} 列，重放去重 {dups} 列，合併 {len(lines)} 列")
    # 寫 ready 之前照候選 load() 的判法看目前檔，否則開服仍會停寫。
    conflicts.extend(check_current(new_root, s_cur, "合併後", writes.get(f"summary-{s_cur}.log")))
    if not conflicts:
        writes["storage-state.txt"] = "ready\n"
    return writes, notes, conflicts


def inside(path, root):
    path, root = os.path.realpath(path), os.path.realpath(root)
    return os.path.normcase(path) == os.path.normcase(root) or \
        os.path.normcase(path).startswith(os.path.normcase(root).rstrip(os.sep) + os.sep)


def run(old_root, new_root, out):
    # 原值（含懸空連結）與解析後都不得已存在；之後檢查、建目錄、寫檔都用解析後的路徑（`x/../y` 不能先建出 x）
    resolved = os.path.realpath(out)
    bare = out.rstrip(os.sep + (os.altsep or "")) or out  # `link/` 會讓 lexists 跟隨懸空連結而回假；只剝本平台的分隔符
    if os.path.lexists(bare) or os.path.lexists(resolved):
        print(f"{out} 已存在：換一個新目錄，避免混到上一次的輸出", file=sys.stderr)
        return 1
    out = resolved
    if not (os.path.isdir(old_root) and os.path.isdir(new_root)):
        print("舊根與私根都要是已存在的 Uploads 目錄（路徑打錯會把舊根當成空的）", file=sys.stderr)
        return 1
    if inside(old_root, new_root) or inside(new_root, old_root):
        print("舊根與私根是同一處或互相包含：檢查參數", file=sys.stderr)
        return 1
    if inside(out, old_root) or inside(out, new_root):
        print(f"{out} 在輸入根裡：輸出要放在兩根以外，工具不得改動兩根", file=sys.stderr)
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
            k = len(copies) + 2
            if "storage-state.txt" in writes:
                report += [f"{k}. 最後複製 storage-state.txt（摘要都蓋好之後；先放 ready 會讓候選讀未合併的摘要）。"]
                k += 1
        else:
            k = 1
            report += ["", "## 驗收"]
        # 伺服器在第一筆有效上傳時才跑 load()，開機本身不印 paused。
        report += [f"{k}. 開服後讓一位已開「分享診斷」的測試玩家完成一趟上傳：console 不得出現 `upload storage paused`，"
                   "私根 summary 多出這一趟；再用取件工具取一次核對。"]
    with open(os.path.join(out, "MERGE.txt"), "w", encoding="utf-8", newline="") as fh:
        fh.write("\n".join(report) + "\n")
    print("\n".join(report))
    return 2 if conflicts else 0


def self_test():
    if not __debug__:
        print("self-test 要啟用 assert：不要帶 -O 或 PYTHONOPTIMIZE", file=sys.stderr)
        return 1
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
        os.makedirs(old)
        os.makedirs(new)
        tree(old, old_files)
        tree(new, new_files)
        before = {p: open(p, "rb").read() for d in (old, new) for p in _walk(d)}
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            rc = run(old, new, out)
        assert before == {p: open(p, "rb").read() for d in (old, new) for p in _walk(d)}, "inputs must stay byte-identical"
        names = os.listdir(out) if os.path.isdir(out) else []
        got = {n: open(os.path.join(out, n), encoding="utf-8", newline="").read() for n in names}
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
    # 審查反例（1215）：候選 load() 會停寫的狀態都不能拿到 ready
    rc, got = case({"storage-state.txt": "ready\n", "Synth/clip-01.log": s(1, 1) + "\n"}, {"index.txt": HEADER + "\nS\t1\n"})
    assert rc == 2 and "index-legacy-missing" in got["MERGE.txt"], got  # RC 測試版留下的孤兒 ready
    rc, got = case(old, dict(new, **{"index.txt": idx_new + "X\tSynth\t33\n"}))
    assert rc == 1 and got == {}, got  # index 列不合伺服器 replay
    rc, got = case(old, dict(new, **{"index.txt": idx_new + "S\t3\n", "summary-3.log": big}))
    assert rc == 2 and "summary-invalid" in got["MERGE.txt"], got  # 只在私根的目前檔超限
    rc, got = case(old, {"storage-state.txt": "ready\n"})
    assert rc == 2 and "index-not-current" in got["MERGE.txt"], got
    rc, got = case(dict(old, **{"storage-state.txt": "pending\n"}), dict(new, **{"storage-state.txt": "ready\n"}))
    assert rc == 0 and set(got) == {"MERGE.txt"} and "不必合併" in got["MERGE.txt"], got  # 私根狀態遮住舊根
    rc, got = case(dict(old, **{"index.txt": idx_old + "S\t3\n"}), {})
    assert rc == 2 and "summary-missing" in got["MERGE.txt"], got  # 不必合併的分支也照候選驗舊根目前檔

    tmp = tempfile.mkdtemp(prefix="mdad-merge-")
    o, n = os.path.join(tmp, "old"), os.path.join(tmp, "new")
    tree(n, new)
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        assert run(o, n, o) == 1 and not os.path.lexists(o), "output must not become an input root"
        os.makedirs(o)
        assert run(o, n, os.path.join(n, "out")) == 1 and not os.path.lexists(os.path.join(n, "out"))
        assert run(n, n, os.path.join(tmp, "out")) == 1
        assert run(os.path.join(tmp, "typo"), n, os.path.join(tmp, "out")) == 1 and not os.path.lexists(os.path.join(tmp, "out"))
    shutil.rmtree(tmp)

    ready_new = {"index.txt": idx_new.replace("S\t2", "S\t1"), "storage-state.txt": "ready\n"}  # 已 ready、目前檔只在舊根
    rc, got = case(old, ready_new)
    assert rc == 0 and got.get("summary-1.log") == old["summary-1.log"] and "storage-state.txt" not in got, got
    rc, got = case(old, dict(ready_new, **{"index.txt": idx_new}))
    assert rc == 0 and got.get("summary-2.log") == old["summary-2.log"], got
    # 第 2 輪反例：溢位時間、CR、被遮住的壞舊檔、帶 .. 的輸出路徑
    rc, got = case(old, dict(new, **{"index.txt": idx_new + row("Synth/clip-03.log@9", 3, "9" * 400, 6) + "\n"}))
    assert rc == 1 and got == {}, got
    cr = dict(old, **{"summary-1.log": '{"srv":1,"u":"Synth","t":"sum",\r"drive":1}\n'})
    rc, got = case(cr, ready_new)
    assert rc == 1 and got == {}, got
    shadowed = {"index.txt": idx_old[:-1], "storage-state.txt": "pending\n", "summary-2.log": '{"srv":1'}
    rc, got = case(shadowed, dict(new, **{"storage-state.txt": "ready\n"}))
    assert rc == 0 and "不必合併" in got["MERGE.txt"], got
    tmp = tempfile.mkdtemp(prefix="mdad-merge-")
    o, n = os.path.join(tmp, "old"), os.path.join(tmp, "new")
    os.makedirs(o)
    tree(n, new)
    before = sorted(os.walk(n))
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        rc = run(o, n, os.path.join(n, "storage-state.txt", "..", "..", "result"))
    assert rc == 0 and sorted(os.walk(n)) == before and os.path.isdir(os.path.join(tmp, "result")), "no dirs created in a root"
    shutil.rmtree(tmp)
    print("merge_upload_roots self-test: 31 cases OK")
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
