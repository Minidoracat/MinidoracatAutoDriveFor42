[h1]Minidoracat MiniMap - AutoDrive for B42 42.22.2-0.38.5[/h1]
[i]2026-12-01[/i]

[b]English summary[/b]
[list]
[*] On some multiplayer servers, AutoDrive no longer gets stuck at "Preparing route" after you press Start, and no longer steers weakly or drives slowly (GitHub #11).
[*] When a server mod stops the game from telling AutoDrive to take its next step, it now switches to a backup timing by itself and shows a one-time notice. Normal servers and single player are unchanged.
[*] On those servers, reversing out of a blocked spot no longer stays in place for the whole attempt.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]部分多人伺服器上，按下開始後不再一直停在「準備路線」，也不再轉向無力、開不快[/b]（GitHub #11）：有些伺服器裝的 MOD 會讓遊戲不再按時通知自駕「該做下一步了」，自駕原本只靠這個通知前進。
[list]
[*] 現在自駕發現這個通知沒來，會自動改用另一個時機繼續開，並在頭上與右上角提示一次（每次進遊戲最多一次）；若那個時機也被拉長，推力會按實際經過的時間補足。一般伺服器與單人照舊，不受影響。
[*] 在這種伺服器上，車子停住一會兒後要倒車脫困時，不再偶爾原地不動、整段倒車沒退半步。
[/list]
[/list]
