[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.46.0[/h1]
[i]2026-12-28[/i]
[b]English summary[/b]
[list]
[*] When wrecks, barriers or narrow gates block the road right after a corner, the car now stops for a second or two to look for a way out, then creeps around. It is not frozen.
[*] Not every corner can be passed. With no way out, it still backs up, reroutes, or hands control back after 15 seconds, as before.
[*] When it can't find a way, a message now tells you to get ready to take over while it keeps trying. Hand-back timing is unchanged.
[*] Small cars now stop a little farther from corners with a lamp post or pillar, so they have room to turn.
[*] Fixed the car waiting between two close rows of barriers, going off course on wide detours, and not lining up with a gate after backing up.
[*] Single-player: slowly pushing past a traffic cone no longer counts as being stuck.
[/list]

[h3]🔄 變更[/h3]
[list]
[*] [b]轉角後面被廢車、路障或窄門擋死時，車會先停一兩秒看出口，再慢慢繞過去[/b]：以前常常先開進轉角才發現出不去，來回倒車後把控制交還給你。
[list]
[*] 停一下是在看路，不是當掉。沒被擋的轉角照舊直接開過去。
[*] 不是每個轉角都過得去。看了沒有路，還是會倒車、改道，15 秒後交還給你。拖車時照舊。
[/list]
[*] [b]找不到走法時，會先出一行字請你準備接手[/b]：以前要等到交還的那一刻才知道。出現之後車還在繼續試，自己找到路開走，那行字就會收掉。交還的時間不變。
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]開小型車過轉角，旁邊有路燈或柱子時常常轉不過去[/b]：現在會停在離轉角遠一點的地方，留出空間再轉。
[*] [b]兩排障礙靠得很近時（例如檢查哨左右交錯的護欄），車會停在兩排中間乾等[/b]：現在停穩就馬上找下一段的走法，找得到就慢慢開過去。
[*] [b]從旁邊大繞一圈時（例如檢查哨旁的院子），常常繞到一半走錯，或開回馬路時撞上路邊的標誌[/b]：現在會先看好開回馬路的那一段，以不超過 10 km/h 走完。拖車時照舊。
[*] [b]轉彎擦到東西、倒車退回來之後，常常沒有重新對準門[/b]（0.44.4 起）：現在車頭對著門就會馬上重新對準。門太窄時還是可能過不去，仍會交還給你。
[*] [b]單人遊戲裡慢慢頂著交通錐開過窄縫，車還在前進卻被交還[/b]（小車最常遇到）：現在車還在動就不算停住。
[/list]
