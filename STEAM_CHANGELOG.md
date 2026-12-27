[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.44.6[/h1]
[i]2026-12-27[/i]
[b]English summary[/b]
[list]
[*] Multiplayer: when a teammate walks from the roadside into your lane, Autopilot now stops early for them. Before, it often braked too late, hit them and pushed them down the road.
[*] If they take a few steps toward the lane and stop again close to the car, the car stops first and then drives on, which costs about 2 to 5 seconds.
[*] A teammate standing still at the edge of your lane could make Autopilot wait until it handed the wheel back. It now drives slowly past them when there is room.
[*] Someone who steps out within about 7 meters of the front may still get bumped, so keep an eye on the road.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] 多人遊戲裡，隊友從路邊走進車道時，之前要等他踏進車道才煞車，常常來不及，把人撞上還一路往前推。現在看到他往車道走，車就會提早停下來讓他。（GitHub #17）
[*] 站著不動、沿著路走、往外走的人，不會讓車停下來。往車道走幾步又停下的人，離車近時車會先停住再走，多花約 2 到 5 秒。
[*] 停著等人時，他如果突然從畫面上消失，車會先等一下（最多 2 秒），確認他不在車頭前才走。
[*] 隊友站在車道邊緣不動時，自駕有時會一直等、最後把方向盤交還給你。現在只要過得去，車會慢慢從他旁邊開過。
[*] 離車頭 7 公尺以內才突然走出來，還是可能輕碰到，請盯著開。
[/list]
