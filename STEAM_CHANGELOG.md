[h1]Minidoracat MiniMap - AutoDrive for B42 42.23.0-0.41.1[/h1]
[i]2026-12-15[/i]

[b]English summary[/b]
[list]
[*] Requires Project Zomboid 42.23.0 or later; older game versions can't load this update.
[*] In the full HUD panels, the status area now has two lines: a large status on top, with the reason, trip and stop below. The start button stays top-right.
[*] Options are split into four groups: Driving, Voice & pauses, Display, and Diagnostics. Your existing settings are kept.
[*] Diagnostic logs are still found after upgrading to 42.23, and turning off diagnostics sharing mid-drive now stops collection at once.
[*] Finishing a trip now pops just one "Trip complete" notice and shows a green "Trip complete" status instead of a red "can't autodrive" line.
[/list]

[h3]🔄 主要變更[/h3]
[list]
[*] [b]需要 Project Zomboid 42.23.0 以上[/b]：42.22 以前的遊戲無法載入這一版。
[*] [b]HUD 狀態區改成兩行（「金屬擬物」「簡約半透明」完整面板）[/b]：第一行是大字狀態，第二行寫原因、行程與第幾站。「啟動自動駕駛」固定在右上角：綠色可以啟動、紅色是自駕中、灰色是按不下去。
[*] [b]被迫停下的原因太長時自動展開[/b]：不必移動滑鼠就能讀完，恢復自駕後面板縮回原高。
[*] [b]設定分成四組[/b]：ESC 的 MOD 選項與小地圖齒輪都分成駕駛、語音與暫停、顯示與外觀、診斷與回報。原本的設定都會保留。
[*] [b]FSD 卡片（坐 Tesla Collection 的車時）重新排版[/b]：右半邊由上到下是狀態、說明、預計抵達、按鈕；右下角多了位置鈕，點了直接選卡片放哪裡。
[*] [b]速度明細先寫答案[/b]：最上面寫目前的目標車速和主要原因。
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]升級到 42.23 後仍找得到診斷紀錄[/b]：複製路徑和匯出會指向實際檔案。伺服器無法確認上傳的資料完整時會先暫停收集，不影響自駕。
[*] [b]中途關掉「分享診斷」會立刻生效[/b]：關掉的當下就停止收集，還沒送出的也一併丟掉。
[*] [b]整份行程走完只提示一次[/b]：只跳「行程完成」，不再同時跳「已抵達」；狀態也改成綠色的「行程完成」，不再用紅字寫無法自動駕駛。
[*] [b]側掛雙翼在窄畫面不再壓到儀表板[/b]：放不下時先收起右翼，或改用金屬版面並提示原因。
[*] [b]Tesla 抵達後直接換車，主按鈕不再失靈[/b]：以前抵達後沒按「完成」就改坐一般車，「啟動自動駕駛」按了沒反應；現在換車後照常啟動。
[*] [b]「航線指揮條」儀表的航線進度條會跟著前進[/b]：以前一直停在起點。
[*] [b]FSD 卡片的按鈕不再重疊[/b]：放不下時先縮小間距、把策略鍵收成方鈕；主按鈕放得下就顯示完整文字，不再卡在縮寫。
[*] [b]MOD 選項的下拉文字不再被截掉[/b]：九種語言改用較短的寫法，原本的設定照舊保留。
[/list]

[h3]✨ 其他[/h3]
[list]
[*] [b]圖示統一[/b]：屍體按鈕改成躺平的人形，新儀表的殭屍改成側臉，不再用骷髏。
[*] [b]提示更清楚[/b]：策略按鈕的提示第一行寫「名稱：開／關」；語音音量拉桿滑過時會顯示目前音量。
[/list]
