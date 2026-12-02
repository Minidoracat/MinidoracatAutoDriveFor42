[h1]Minidoracat MiniMap - AutoDrive for B42 42.22.2-0.38.6[/h1]
[i]2026-12-02[/i]

[b]English summary[/b]
[list]
[*] In places with many obstacles, such as player bases, the game no longer stutters as long when AutoDrive decides it cannot get around something. It still makes the same decision as before.
[*] When AutoDrive drives through roadside bushes and happens to recalculate or change its route at that moment, the car no longer suddenly loses speed.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]在障礙物很多的地方（例如玩家基地）找不到路繞過時，畫面不再頓那麼久[/b]：0.38.3 起，自駕判斷「這裡繞不過去」時，每次要多花不少時間計算，畫面會短暫卡一下。現在同樣的判斷算得比較快，判斷的結果和以前完全一樣。
[*] [b]車子壓在路外樹叢裡時，自駕重新計算路線的那一小段不再突然掉速[/b]：繞行壓進路外樹叢時，若自駕剛好在換路線或重新計算這段路，原本那一瞬間不會抵消樹叢的阻力，車速會掉一截（實際紀錄從約 35 km/h 掉到 20 km/h）。現在這段時間照樣抵消；玩家按住按鍵或車身傾斜時，照舊不出力。
[/list]
