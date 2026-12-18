[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.43.0[/h1]
[i]2026-12-19[/i]
[b]English summary[/b]
[list]
[*] When towing, autodrive slows earlier if the trailer nears obstacles inside a turn, and takes a wider line at right-angle turns when a car is parked at the exit and there is room.
[*] With animal slowdown on, towing vehicles now also slow down or wait for small animals, lowering the risk of the trailer coming loose.
[*] If the destination is right nearby but fenced off, autodrive stops and asks you to take over instead of turning around again and again.
[*] Autodrive avoids slopes beside the road when steering around obstacles; long trailers stop before slopes that could catch the underside.
[*] In multiplayer, the panel and side wings remember whether they were collapsed after you log back in.
[/list]
[h3]🔧 修正[/h3]
[list]
[*] 多人重新登入後，自動駕駛面板和左右兩翼會記住上次的收合狀態，速度明細也會回到上次的位置。偏好保存在這台電腦，分割畫面的每個玩家各自記錄。
[*] 拖掛過彎時，掛車若比預期更靠近內側障礙物，自駕會提早減速。過彎後需要繞車時，會等到出彎才換道，並檢查掛車會不會擦到停放的車輛；如果空間不足，會停車等候或交還駕駛。
[*] 拖掛在直角彎前遇到出口停車時，若兩側空間足夠，自駕會嘗試沿彎道外側多走一段，等掛車通過再回到路中央。
[*] 拖掛倒車時也會檢查車頭回正的一側。遇到倒退也無法增加出彎空間的障礙，會停等並依設定嘗試改道，不再反覆倒車。
[*] 拖掛時若已開啟動物減速，也會為小型動物減速或停等，降低撞擊後脫鉤的風險。未拖掛、關閉動物減速及手動選擇的閃避範圍都不變。
[*] 長車在髮夾彎前起步時，減少因彎道另一側的障礙物而反覆倒車的情況。車頭還沒轉正時，也會留意路肩的石頭。
[*] 在障礙物密集處尋找繞路路線時，減少重複計算。
[*] 轉進狹窄車道時，如果車身放得下，會嘗試走得更靠近車道中心。空間不足、地面不能行駛或未獲准進入時，仍會停在路上。
[*] 自駕繞障時會避開旁邊的斜坡。長掛車遇到可能卡住車底的坡面時，會在坡前停車或另找路線。較短的掛車過坡時，會等車尾離坡才恢復速度。
[*] 目的地隔著圍欄等障礙物，反覆嘗試調頭仍進不了到站範圍時，改為提示無法抵達，請駕駛接手。
[*] 起步調頭時若前後都有車擋住，會先停下等候，避免低速轉向時車尾掃到旁車。
[*] 急轉閃避時較不容易被拉回靠近彎內的燈柱。
[*] 多人伺服器搬移診斷資料時，如果舊資料還在、搬移目的地已有檔案，會暫停收件，等管理員確認資料後再恢復。
[/list]
