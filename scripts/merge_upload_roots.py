"""42.23 雙根上傳資料的離線合併。舊 0.41.0 在 42.23 跑過後，1222h 以前的伺服器以 index-source 停寫，照這裡合併才恢復；
1223a 起伺服器自己以私根為準接著收、不合併，只有要把舊根目前那份 summary 也併進去時才需要（要在接手前、停服時做）。
首搬前私根 Uploads 已存在（殘留片段或空資料夾）時候選以 private-root-exists 停寫，也照這裡核對。

    python scripts/merge_upload_roots.py <舊根 Uploads> <私根 Uploads> <輸出目錄>
    python scripts/merge_upload_roots.py --self-test

舊根＝<cache>/Lua/MinidoracatAutoDrive/Uploads，私根＝<cache>/mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/Uploads。
兩根都只讀；輸出目錄必須不存在。停服、兩根先整包備份後再跑，照輸出的 MERGE.txt 把檔案複製進私根，storage-state.txt 最後複製。
結束碼：0＝輸出完成或不必合併、2＝衝突（只寫 MERGE.txt，要人工裁定）、1＝用法、路徑或讀檔錯誤（含 index 不合伺服器規則）。
候選只在第一筆有效上傳時檢查（不是開機），所以驗收要實際收一趟。

為什麼雙索引分支只合併 summary：舊碼在 42.23 第一次開機就把完整索引 compact 進私根（之後的列都追加在私根），片段缺私檔時伺服器
自己會讀舊根；只有舊根最後一個 S 指的 summary-N 被第一次追加遮住（appender 不複製舊根內容）。其他 summary-N
兩根都有＝舊碼輪替時整檔覆寫過，舊根那份是上一輪、0.41.0 本來就會丟掉，留在 Lua/ 與備份。
"""
import contextlib
import io
import json
import math
import os
import re
import shutil
import sys
import tempfile

import upload_index as UI

HEADER = "# type\tid\tserverTs\tfolder\tslot\tbytes\tkind\tpri\ttrig\trev\tveh\tx\ty\tuser\tdrive"
SUM_FILES = 8
SUM_FILE_MAX = 1048576
SLOTS = 32
CLIP_MAX = 1000000
SUM_LINE = re.compile(r'^\{"srv":(\d+),"u":("(?:[^"\\]|\\.)*"),')


def units(s):
    """伺服器的長度＝Kahlua #＝UTF-16 單位。"""
    return len(s.encode("utf-16-le")) // 2


def is_junction(path):
    """os.path.isjunction／DirEntry.is_junction 是 3.12 才有：舊版在 Windows 看 reparse point，POSIX 沒有 junction。"""
    if hasattr(os.path, "isjunction"):
        return os.path.isjunction(path)
    return bool(getattr(os.lstat(path), "st_file_attributes", 0) & 0x400) if os.path.lexists(path) else False


def strict_ids(root, clip):
    """首搬只能認同一筆上傳：index 的 drive／trig 是數值時，檔頭同欄必須是相同的有限數。
    取件工具的 UI.local_state 對缺欄、非數字與 0.5 內的差寬鬆（讀圖用），這裡不能沿用。
    兩邊都是同一個 double 經 Kahlua tostring 寫出（MDAD_Upload jnum、MDAD_UploadServer numCell），真資料必定完全相等。"""
    with open(UI.clip_path(root, clip), "rb") as fh:
        first = fh.readline().decode("utf-8", "replace")
    try:
        head = json.loads(first)
    except ValueError:
        head = None
    for k in ("drive", "trig"):
        try:
            iv = float(clip[k])
        except (TypeError, ValueError):
            continue
        if not math.isfinite(iv):
            continue
        hv = head.get(k) if isinstance(head, dict) else None
        if isinstance(hv, bool) or not isinstance(hv, (int, float)) or not math.isfinite(hv) or hv != iv:
            return f"首行 {k} 與 index 不符或缺值（不能認定是同一筆上傳）"
    return None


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
    """照伺服器 replay() 的規則驗每一列（比它嚴不比它鬆）；回傳 (C 列 id→整列, 最後 S, 現存片段相對路徑→C 列)，檔案不存在回 None。"""
    lines = read_lines(path)
    if lines is None:
        return None
    if not lines or lines[0] != HEADER:
        raise ValueError(f"{path}：檔頭不符")
    rows, last_s, live = {}, None, {}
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
            live[(folder, int(t[4]))] = dict(zip(UI.COLS, t))
        elif t[0] == "X" and len(t) == 3:
            if not int_in(t[2], 1, SLOTS):
                raise ValueError(f"{path}:{no}：X 列槽號不合 {line[:80]!r}")
            live.pop((t[1], int(t[2])), None)
        elif t[0] == "S" and len(t) == 2 and int_in(t[1], 1, SUM_FILES):
            last_s = int(t[1])
        else:
            raise ValueError(f"{path}:{no}：無法辨識的列 {line[:80]!r}")
    if last_s is None:
        raise ValueError(f"{path}：沒有 S 列")
    return rows, last_s, {f"{folder}/clip-{slot:02d}.log": clip for (folder, slot), clip in live.items()}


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
        return [f"{label} {name}（目前檔）是空檔：有 ready 就會以 summary-invalid 停寫。兩根都有索引、都沒有狀態檔時，"
                "1223a 起伺服器會先試著自己退回前一份；收過一趟仍停寫才要人工處理"]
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
            # 候選首搬時私根目錄已存在就停寫（private-root-exists）：引擎讀不到被私檔遮住的舊片段。這裡逐檔比對，
            # 只有舊索引現存片段且兩根位元組相同才算重放；其餘留給人工，工具不刪檔。
            for rel, clip in old_idx[2].items():
                src = UI.clip_path(old_root, clip)
                if os.path.islink(src) or os.path.islink(os.path.dirname(src)) or is_junction(os.path.dirname(src)):
                    raise ValueError(f"{src}：舊片段必須是獨立檔案")
                if os.path.isfile(src) and os.stat(src).st_size > CLIP_MAX * 4:
                    raise ValueError(f"{src}：舊片段過大")
                reason = UI.local_state(old_root, clip) or strict_ids(old_root, clip)
                if reason:
                    conflicts.append(f"舊根 {rel}：{reason}")
            count = 0
            for path in _walk(new_root):
                count += 1
                rel = os.path.relpath(path, new_root).replace(os.sep, "/")
                old_path = os.path.join(old_root, rel)
                if rel in old_idx[2] and os.path.isfile(old_path) and os.stat(path).st_nlink == 1:
                    with open(old_path, "rb") as old, open(path, "rb") as new:
                        if os.fstat(old.fileno()).st_size == os.fstat(new.fileno()).st_size and old.read() == new.read():
                            continue
                conflicts.append(f"私根殘留 {rel}：不是舊 index 現存片段的獨立同內容副本，候選會以 private-root-exists 停寫，要人工裁定")
            if not conflicts:
                notes.append(f"私根已核對 {count} 個片段：先複製 index 與列出的摘要，再放 ready")
                with open(os.path.join(old_root, "index.txt"), encoding="utf-8", newline="") as fh:
                    writes["index.txt"] = fh.read()
                cur = read_summary(os.path.join(old_root, f"summary-{old_idx[1]}.log"))
                if cur is not None:
                    writes[f"summary-{old_idx[1]}.log"] = "".join(line + "\n" for _, _, line in cur)
                writes["storage-state.txt"] = "ready\n"
        else:
            notes.append("兩根都沒有 index.txt：候選當新服，不必合併")
        return writes, notes, conflicts
    new_rows, s_cur, _ = new_idx
    if old_idx is None:
        notes.append("舊根沒有 index.txt：私根就是全部，只需寫 ready")
        s0 = None
    else:
        old_rows, s0, _ = old_idx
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
    # 舊版漏寫 S 列：私根的下一份只要有一筆不早於合併後的目前檔，寫了 ready 就會在下次輪替蓋掉它。伺服器沒有 ready 時
    # 照同一條停寫（summary-newer；過長 summary-next）。目前檔是空檔或不該缺時，由下面 check_current 報。
    def text(rows):
        return None if rows is None else "".join(line + "\n" for _, _, line in rows)

    def times(body):
        return [int(t) for t in re.findall(r'\{"srv":(\d+)', body)]

    name, following = f"summary-{s_cur}.log", f"summary-{s_cur % SUM_FILES + 1}.log"
    cur = text(read_summary(os.path.join(new_root, name)))
    if cur != "":  # 私根是空檔時伺服器會退回前一份，不能拿舊根同名那份補上就當完整
        cur = writes.get(name, cur)
    after = text(read_summary(os.path.join(new_root, following))) or ""
    floor = min(times(cur)) if cur else 0 if cur is None and s_cur == 1 else math.inf
    if units(after) > SUM_FILE_MAX:
        conflicts.append(f"私根 {following}（下一份）{units(after)} 單位超過 {SUM_FILE_MAX}：候選會以 summary-next 停寫，要人工核對")
    elif after and max(times(after)) >= floor:
        conflicts.append(f"私根 {following} 比索引指的目前檔 {name} 新：索引少一列 S，要人工核對")
    # 寫 ready 之前照候選 load() 的判法看目前檔，否則開服仍會停寫。
    conflicts.extend(check_current(new_root, s_cur, "合併後", cur))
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
        report += ["", "## 衝突（沒有輸出任何要複製的檔）",
                   "裁定前保持停服，或先關掉沙盒的診斷收集：1223a 起開服收到第一筆就可能以私根為準自動接手。"]
        report += [f"- {c}" for c in conflicts]
    else:
        for name, text in writes.items():
            with open(os.path.join(out, name), "w", encoding="utf-8", newline="") as fh:
                fh.write(text)
        copies = [n for n in writes if n != "storage-state.txt"]
        if copies or "storage-state.txt" in writes:
            steps = ["兩根整包備份並記 sha256。"]
            if copies and "storage-state.txt" in writes:
                steps.append("先在私根 Uploads/ 建 storage-state.txt，內容寫 pending：沒有這個檔時伺服器會自動接手，複製到一半也會被當成完整。")
            steps += [f"複製 {n} 到私根 Uploads/（覆蓋），核對 sha256 和輸出的那份相同。" for n in copies]
            if "storage-state.txt" in writes:
                steps.append("最後複製 storage-state.txt 到私根 Uploads/" + ("，蓋掉 pending 那份（上面都核對過才能解除停寫）。" if copies else "。"))
            report += ["", "## 複製步驟（停服中）"] + [f"{i}. {s}" for i, s in enumerate(steps, 1)]
            k = len(steps) + 1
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
    def clip(drive):
        return '{"t":"clip","drive":%d,"trig":100}\n' % drive

    def row(cid, slot, ts, drive):
        return "\t".join(["C", cid, str(ts), "Synth", str(slot), str(units(clip(drive))), "stuck", "2", "100",
                          "1209e", "Base.Car", "10", "20", "Synth", str(drive)])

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
    order = [got["MERGE.txt"].index(t) for t in ("寫 pending", "複製 summary-2.log", "最後複製 storage-state.txt")]
    assert order == sorted(order), got["MERGE.txt"]  # 沒有 pending 擋著，複製到一半開服會自動接手

    # 索引漏了 S 3：寫 ready 會讓輪替蓋掉較新的一份；連清空都失敗時新列接在上一輪後面；目前檔可能只在舊根
    # 時鐘倒退時較新的不在最後；換行沒寫進去時兩筆黏成一列；同一毫秒也算新
    for tail, base in ((s(900, 9), new), (s(20, 8) + "\n" + s(900, 9), new), (s(900, 9), {"index.txt": idx_new}),
                       (s(900, 9) + "\n" + s(20, 8), new), (s(20, 8) + s(900, 9), new), (s(100, 9), new)):
        rc, got = case(old, dict(base, **{"summary-3.log": tail + "\n"}))
        assert rc == 2 and set(got) == {"MERGE.txt"} and "索引少一列 S" in got["MERGE.txt"], got
    rc, got = case(old, dict(new, **{"summary-3.log": s(20, 8, ',"pad":"%s"' % ("x" * SUM_FILE_MAX)) + "\n"}))
    assert rc == 2 and set(got) == {"MERGE.txt"} and "summary-next" in got["MERGE.txt"], got
    rc, got = case(old, dict(new, **{"summary-3.log": s(20, 8) + "\n"}))  # 上一輪留下的下一份：照常合併
    assert rc == 0 and got["storage-state.txt"] == "ready\n", got
    rc, got = case(old, dict(new, **{"summary-2.log": "", "summary-3.log": s(90, 9) + "\n" + s(20, 8) + "\n"}))
    assert rc == 2 and set(got) == {"MERGE.txt"} and "空檔" in got["MERGE.txt"], got  # 舊根同名那份不能補上空檔
    rc, got = case(dict(old, **{"index.txt": idx_old.replace("S\t2", "S\t1")}),  # 換檔斷在空檔：只報空檔
                   dict(new, **{"summary-1.log": s(300, 3) + "\n", "summary-2.log": "", "summary-3.log": s(20, 8) + "\n"}))
    assert rc == 2 and "空檔" in got["MERGE.txt"] and "索引少一列 S" not in got["MERGE.txt"], got
    rc, got = case({"index.txt": idx_old.replace("S\t2", "S\t1")},  # 滿一圈換到第 1 份斷在空檔，舊根沒有摘要
                   {"index.txt": idx_new + "S\t1\n", "summary-8.log": s(500, 3) + "\n", "summary-1.log": "",
                    "summary-2.log": s(20, 8) + "\n"})
    assert rc == 2 and "空檔" in got["MERGE.txt"] and "索引少一列 S" not in got["MERGE.txt"], got
    rc, got = case({}, new)  # 只差狀態檔：沒有檔要複製就不必先放 pending
    assert rc == 0 and set(got) == {"MERGE.txt", "storage-state.txt"} and "pending" not in got["MERGE.txt"], got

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
    # 1215（agy Neon）：私根目錄已存在、沒有 index／summary／狀態檔，候選會停寫；離線照它的首搬產出（不刪任何檔）
    moved = {"index.txt": idx_old, "summary-2.log": old["summary-2.log"], "storage-state.txt": "ready\n"}
    old_clips = dict(old, **{"Synth/clip-01.log": clip(1), "Synth/clip-02.log": clip(2)})
    rc, got = case(old_clips, {})
    assert rc == 0 and {n: got.get(n) for n in moved} == moved, got
    same = {"Synth/clip-01.log": clip(1)}
    rc, got = case(old_clips, same)
    assert rc == 0 and {n: got.get(n) for n in moved} == moved, got
    # 同長度、trig 非數字或缺欄：取件工具寬鬆放過，首搬不能認作同一筆（Astra 審查 1219）
    for invalid in (clip(1)[:-2], clip(5), clip(1).replace("100", "101"), clip(1).replace('"trig":100', '"trig":"a"'),
                    clip(1).replace('"trig":100', '"x":"1234"')):
        wrong = {"Synth/clip-01.log": invalid}
        rc, got = case(dict(old_clips, **wrong), wrong)
        assert rc == 2 and set(got) == {"MERGE.txt"} and "clip-01.log" in got["MERGE.txt"], got
    # index trig 100.5、檔頭 100：取件容差 0.5 放過，首搬要求完全相等（Astra 第 2 輪 1219）
    frac = idx_old.replace(row("Synth/clip-01.log@100", 1, 100, 1),
                           row("Synth/clip-01.log@100", 1, 100, 1).replace("\t2\t100\t1209e", "\t2\t100.5\t1209e"))
    assert frac != idx_old
    rc, got = case(dict(old_clips, **{"index.txt": frac}), same)
    assert rc == 2 and set(got) == {"MERGE.txt"} and "clip-01.log" in got["MERGE.txt"], got
    saved_junction = getattr(os.path, "isjunction", None)  # Python 3.10／3.11 沒有 os.path.isjunction（agy Carbon 審查 1219）
    if saved_junction:
        del os.path.isjunction
    try:
        rc, got = case(old_clips, same)
        assert rc == 0 and {n: got.get(n) for n in moved} == moved, got
    finally:
        if saved_junction:
            os.path.isjunction = saved_junction
    rc, got = case({"index.txt": HEADER + "\nS\t1\n"}, {})
    assert rc == 0 and set(got) == {"MERGE.txt", "index.txt", "storage-state.txt"}, got
    rc, got = case(old, same)
    assert rc == 2 and set(got) == {"MERGE.txt"} and "無檔" in got["MERGE.txt"], got
    rc, got = case(dict(old_clips, **{"index.txt": idx_old + "X\tSynth\t1\n"}), same)
    assert rc == 2 and set(got) == {"MERGE.txt"} and "clip-01.log" in got["MERGE.txt"], got
    for private, why in (({"Synth/clip-01.log": "y\n"}, "同名異內容"), ({"Synth/clip-03.log": "y\n"}, "舊 index 沒有的槽"),
                         ({"Other/clip-01.log": "y\n"}, "舊 index 沒有的玩家")):
        rc, got = case(old_clips, private)
        assert rc == 2 and set(got) == {"MERGE.txt"} and next(iter(private)) in got["MERGE.txt"], (why, got)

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
    from unittest.mock import patch
    with tempfile.TemporaryDirectory(prefix="mdad-mergetree-") as d:
        o, n, out = (os.path.join(d, name) for name in ("old", "new", "out"))
        tree(o, old_clips)
        tree(n, {"Other/clip-01.log": clip(1)})
        scan = os.scandir

        def deny(path):
            if path == os.path.join(n, "Other"):
                raise PermissionError(path)
            return scan(path)

        with patch.object(os, "scandir", deny), contextlib.redirect_stderr(io.StringIO()):
            assert run(o, n, out) == 1 and not os.path.lexists(out), "unreadable directory must not yield ready"
        os.remove(os.path.join(n, "Other", "clip-01.log"))
        os.makedirs(os.path.join(n, "Synth", "clip-01.log"))
        with contextlib.redirect_stderr(io.StringIO()):
            assert run(o, n, out) == 1 and not os.path.lexists(out), "a directory must not shadow a legacy clip"
    print("merge_upload_roots self-test: 59 cases OK")
    return 0


def _walk(d, nested=False):
    # os.walk 預設忽略無法列舉的子目錄；少驗一檔就不能給 ready。
    with os.scandir(d) as entries:
        for item in entries:
            if item.is_symlink() or is_junction(item.path):
                raise ValueError(f"{item.path}：請使用沒有連結的備份目錄")
            if item.is_dir():
                if nested:
                    raise ValueError(f"{item.path}：玩家目錄下不能有子目錄")
                yield from _walk(item.path, True)
            elif item.is_file():
                yield item.path
            else:
                raise ValueError(f"{item.path}：不是一般檔案")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if len(sys.argv) != 4:
        print(__doc__, file=sys.stderr)
        sys.exit(1)
    sys.exit(run(*sys.argv[1:]))
