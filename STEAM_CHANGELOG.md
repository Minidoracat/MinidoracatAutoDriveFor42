[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.46.4[/h1]
[i]2027-01-02[/i]
[b]English summary[/b]
[list]
[*] In sharp bends, Autopilot no longer swings as wide around a parked car, so it bumps into the fence or the car far less often: it moves to the inside first and slows down only if needed. (GitHub #23)
[*] It also no longer drops to about 3 km/h there unless it really stopped first.
[*] Large trucks can still touch the parked car in very narrow sharp bends. That will be fixed separately.
[*] Multiplayer: takes effect after the server updates and restarts, the next time you connect.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]很急的彎裡閃停著的車時，車子會甩到彎外側的圍籬，或貼到停著的車[/b]（GitHub #23）：現在會先往彎內靠一點，外側還是太窄才在進彎前放慢（最慢約 12 km/h）。
[list]
[*] 急彎裡沒停過就慢到像在爬的情形也一起拿掉了：空間夠就照平常的速度過。
[*] 畫面很卡時，車子會甩得更遠，所以會再多慢一點。
[*] 只影響轉角超過 20 度、而且正在閃東西的彎，其他路段照舊。
[*] 大貨車在很窄的急彎還是可能貼到停著的車，之後另外修。
[*] 單人更新後生效；多人要等伺服器更新並重新啟動，玩家下次連線生效。
[/list]
[/list]
