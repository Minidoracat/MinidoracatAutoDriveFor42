[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.43.1[/h1]
[i]2026-12-23[/i]
[b]English summary[/b]
[list]
[*] Obstacles and parked cars on the outside of a turn were sometimes missed, especially right after steering around something. Autodrive now keeps watching that side and slows, stops or finds another way.
[*] If a new obstacle shows up ahead while it is already steering around another, autodrive rechecks the path at once and stops if it no longer fits.
[*] Towing no longer stops at every bend with trees or parked cars beside it: it continues when both the vehicle and trailer fit. Trailers 10 m or longer still stop and wait.
[*] If the trailer would clip something on the inside of a bend, autodrive pauses before the bend and takes a tighter line for that bend only.
[*] Dedicated servers that stopped collecting shared diagnostics because the game updated to 42.23 before this mod now resume automatically. Driving was never affected.
[/list]
[h3]🔧 修正[/h3]
[list]
[*] 過彎時，彎道外側的路障和停車有時會看漏，繞過前一個障礙後可能直接撞上。現在會一直留意彎道外側，提早減速、停車或另找路線。很窄的小路遇到尖角時，外側仍可能看漏。
[*] 繞行到一半，前方路線上才看見新的障礙物時，會馬上重新確認這條路線過不過得去；過不去就停下，不再照原路線開過去。
[*] 低速繞過狹窄處時，路線上出現擋路的東西也會停下，不再繼續往前開。
[*] 拖掛接近彎道時，彎邊有樹或停車不再一律停下等候：先確認照原本的路線，車頭和掛車都過得去就繼續開；過不去、或前方還沒看清楚時照舊停下。十公尺以上的長掛車這次不變，仍會停下等候。
[*] 拖掛接近彎道時，如果照原本的大彎會擦到彎道內側的樹或柱子，會先在彎前停一下，只替這一個彎改走較小的弧度讓開再繼續開；其他彎的走法和速度不變，還是過不去就照舊停下。
[*] 拖掛停在直角彎前時，如果當時前方地圖還沒載入完，載入後會再試一次沿彎道外側通過。
[*] 拖掛正在繞過障礙、後面緊接著又有下一個障礙時，自駕不再中途出錯，會接著處理下一個障礙。
[*] 專用伺服器有開啟「收集診斷資料」時，如果遊戲比本 MOD 先更新到 42.23，之後可能一直停收診斷資料。現在會自動恢復，接著新位置的資料收，舊位置的紀錄留在原處；資料不完整時仍會暫停，處理步驟見完整說明。這個問題不影響自動駕駛。
[/list]
