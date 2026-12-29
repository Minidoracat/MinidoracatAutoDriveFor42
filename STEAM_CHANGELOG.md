[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.46.2[/h1]
[i]2026-12-29[/i]
[b]English summary[/b]
[list]
[*] On straight roads, Autopilot no longer drops to about 3 km/h for no reason when going around a parked car. It now creeps past only after really stopping in front of that car. Sharp bends are unchanged. (GitHub #21)
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]在直路上繞過停著的車時，自動駕駛有時沒必要地慢到像在爬[/b]（GitHub #21，0.23.0 起）：旁邊空間比較窄時，沒停過也會一路降到約 3 km/h，每台車多花約 10 秒。現在只有真的在那台車前停下來過，才會這樣慢慢貼過去。急彎照舊。
[/list]
