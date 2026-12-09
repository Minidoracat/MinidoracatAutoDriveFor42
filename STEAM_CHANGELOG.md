[h1]Minidoracat MiniMap - AutoDrive for B42 42.22.2-0.41.0[/h1]
[i]2026-12-09[/i]

[b]English summary[/b]
[list]
[*] RKC's Abrams tank and Bradley IFV can now autodrive. Before, AutoDrive stopped right away with "brake force reading is near zero", or sat still and handed back control as stuck.
[*] Read the vehicle's driver's manual first (or turn off Trucksmith's "Driving needs the driver's manual" sandbox option); otherwise these vehicles won't move by hand or with AutoDrive.
[*] Tanks slow to about 12 km/h before a sharp turn into a narrow road. On very narrow roads they may still lightly touch a roadside object at the corner, then back up and carry on.
[*] Vehicles up to 4 meters wide no longer get the "could not read this vehicle's body or driving data" notice (the limit was 3.5 meters).
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]RKC 的 Abrams 坦克、Bradley 戰車現在可以自動駕駛[/b]：以前一按自動駕駛就停下，顯示「煞車力讀數接近零」，或原地停十幾秒後以「受困」交還。現在會正常起步。
[list]
[*] 原因：它們的前置 Trucksmith 會在車停著時鎖住煞車，只有玩家按方向鍵才放開。現在自動駕駛開著這台車時，Trucksmith 會當作有人在開、放開煞車。
[*] 這些車要先讀過該車的駕駛手冊（或伺服器在沙盒把 Trucksmith 的「駕駛需要駕駛手冊」關掉），不然手開也開不動。
[*] 坦克又長又寬，急轉進窄路前會先放慢到約 12 km/h 再轉。路太窄時仍可能輕輕碰到轉角的路邊物，會自己倒退修正再繼續開。
[*] 讓位給玩家（按方向鍵接手）、停止自動駕駛之後，駐車煞車照 Trucksmith 原本的規則運作。
[/list]
[*] [b]車身比較寬的模組車不再誤報「讀不到車身資料」[/b]：以前車寬超過 3.5 公尺的車，一按自動駕駛就跳「讀不到這台車的車身或行駛資料」，其實是寬度超過上限。現在上限放寬到 4 公尺。
[/list]
