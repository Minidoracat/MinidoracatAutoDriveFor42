<!-- 指南網址：https://steamcommunity.com/sharedfiles/filedetails/?id=3817845953 -->
<!-- Steam guide source (English): the full reference for this mod; the Workshop description only summarizes. Format and sync: pz-family-docs/release.md「完整說明：Steam 指南」 -->
<!-- 標題：📖 AutoDrive Mod Guide: Devices, Trips, Driving Behavior & Road Requirements -->
<!-- 摘要：Illustrated guide to the Minidoracat AutoDrive mod: getting the GPS Navigator and Autopilot Module, loot spots and crafting parts, multi-target trips, the driver HUD, dashboard styles and voice, driving behavior, power and fuel, and road requirements for mod maps, plus how to report problems. -->
=== 🚀 Quick start
[b]繁體中文版：[/b][url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817845856]自動駕駛 AutoDrive MOD 完整說明[/url]

The mod on Steam Workshop:
https://steamcommunity.com/sharedfiles/filedetails/?id=3792675881

{{img:first-drive-en.gif}}
[i]This car already has the Autopilot Module and a running engine: set a target on the map, press Engage, and it drives off by itself.[/i]
{{img:follow-route.gif}}
[i]It follows the blue route through the bend and the junction by itself.[/i]
[olist]
[*] [b]Get the device[/b]: loot or craft an [b]Autopilot Module[/b] (places and parts in "Where to find them"). You only need a GPS if the sandbox settings require one; see "GPS requirement".
[*] [b]Install[/b]: beside the vehicle, via [b]right-click or Vehicle Mechanics[/b] (screwdriver, vehicle battery, Electrical 1).
[*] [b]Plan a route[/b]: sit in the driver's seat, then open the world map and right-click where you want to go → "Set navigation target".
[*] [b]Engage[/b]: start the engine, keep the car still, then press "Engage Autodrive" on the panel above the dashboard.
[*] [b]Take over[/b]: steer, accelerate or brake anytime.
[/olist]
[list]
[*] [b]Personal settings[/b]: the "Minidoracat Autodrive" page in ESC → Options → Mods, or the four "Autodrive:" categories under the MiniMap gear.
[*] [b]Server rules[/b]: sandbox options.
[/list]
=== 🧰 Devices and recipes
{{img:05-autodrive-items-en.jpg}}
[h3]Devices[/h3]
[list]
[*] [b]In the vehicle[/b]: the GPS and the Autopilot Module each have a part slot on supported vehicles; install or remove them by right-clicking the vehicle or in Vehicle Mechanics.
[*] [b]Vehicles without the slots[/b]: those with no battery, no usable installation area or more than 253 parts of their own.
[*] [b]Very long vehicles[/b]: for example, the ANCHOR mobile base mod (about 10 m) can be fitted and driven. It slows down and turns in early at a right-angle turn into a narrow road, but it may still hit lampposts or signs at right-angle turns between wide roads or when turning around on a narrow road, so keep an eye on it.
[*] [b]Removal[/b]: keeps charge and data.
[*] [b]Handheld GPS[/b]: also works from your inventory with a battery; it drains only its own battery but still adds the GPS fuel cost.
[*] [b]Sandbox toggles[/b]: separate ones for crafting and loot spawns.
[/list]
[h3]GPS requirement[/h3]
[list]
[*] [b]Not needed by default[/b]: you only need a GPS to set a destination when the sandbox option "Navigation requires a GPS Navigator" is on.
[*] [b]Any one of these counts[/b]:
[list]
[*] Handheld GPS: on you, with a battery that still has charge
[*] Installed GPS: in the vehicle you are sitting in, with charge in the vehicle battery. It doesn't count while you are outside, so get in before you pick a destination
[*] [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3816406671]Map Watch[/url] (optional mod): worn, charged and fitted with a Positioning Module
[/list]
[*] [b]With none of them[/b]: MiniMap locks the route and targets and shows a notice.
[/list]
[h3]Learning the recipes (three ways)[/h3]
[list]
[*] [b]Read the manual[/b]: one Electronic Navigation Repair Manual teaches both; containers that already spawned their loot won't get one.
[*] [b]Research[/b]: doesn't consume the item; levels below.
[*] [b]Auto-learn[/b]: levels below; multiplayer grants them on login.
[/list]
[table]
[tr][th]Method[/th][th]GPS Navigator[/th][th]Autopilot Module[/th][/tr]
[tr][td]Research[/td][td]Electrical 3: its own recipe[/td][td]Electrical 3: the GPS recipe; Electrical 6: its own recipe[/td][/tr]
[tr][td]Auto-learn[/td][td]Electrical 6[/td][td]Electrical 8[/td][/tr]
[tr][td]Crafting[/td][td]Electrical 3[/td][td]Electrical 6[/td][/tr]
[/table]
=== 🧰 Where to find them: loot and crafting parts
<!-- 本章對應戰利品表與配方：改了配方、搜刮生成或零件來源，要同步改這章（繁中稿同章） -->
[h3]Loot spots[/h3]
[table]
[tr][th]Item[/th][th]Where to loot[/th][/tr]
[tr][td]GPS Navigator[/td][td]Military electronics storage, electronics stores, engineer tool lockers, warehouse electronics crates[/td][/tr]
[tr][td]Autopilot Module (rarer)[/td][td]Military electronics storage, the radio factory, electronics store computer sections[/td][/tr]
[tr][td]Repair manual[/td][td]Military electronics storage, electronics stores, bookstore/library computer shelves, magazine racks[/td][/tr]
[/table]
If the server disables loot spawns, crafting is the only way.
[h3]Crafting parts[/h3]
Plus a screwdriver.
[table]
[tr][th]Item[/th][th]Parts[/th][/tr]
[tr][td]GPS Navigator[/td][td]Scrap Electronics ×4, Radio Receiver ×1, Electrical Wire ×1[/td][/tr]
[tr][td]Autopilot Module[/td][td]GPS Navigator ×1, Scrap Electronics ×6, Scanner Module ×1, Amplifier ×1, Electrical Wire ×2[/td][/tr]
[tr][td]Scanner Module[/td][td]Scrap Electronics ×4, Radio Receiver ×1, Electrical Wire ×1 (needs Electrical 6; no recipe to learn)[/td][/tr]
[/table]
[h3]Where the parts come from[/h3]
[table]
[tr][th]Part[/th][th]How to get it[/th][/tr]
[tr][td]Scrap Electronics, Electrical Wire[/td][td]Dismantle electronics (radios, TVs, walkie-talkies…); wire is also common in tool containers[/td][/tr]
[tr][td]Radio Receiver[/td][td]Dismantle radios, walkie-talkies, manpack or ham radios (higher Electrical = better odds), or loot military electronics storage, the radio factory, engineer lockers, cyber cafés, school labs[/td][/tr]
[tr][td]Amplifier[/td][td]Always from dismantling a Speaker; sometimes from radios, walkie-talkies and TVs[/td][/tr]
[tr][td]Scanner Module[/td][td][b]Cannot be dismantled from anything[/b]; craft it (table above) or loot it: best in military electronics storage and the radio factory, then engineer lockers, cyber cafés, school labs; often in the back of radio vans (LBMW Radio Van, Triple-N Van); very rarely from foraging junk[/td][/tr]
[/table]
=== 🧰 Multi-target trips
[list]
[*] [b]Open a trip[/b]: from the MiniMap magnifier or [b];[/b].
[*] [b]Add targets[/b]: from search or map right-click: append, insert or go there first.
[*] [b]Limit[/b]: up to 16 targets; reorder and preview.
[/list]
[h3]Auto / Step[/h3]
[list]
[*] [b]Auto[/b] (default for new trips): ordinary targets continue after stopping.
[*] [b]Waits for you[/b]: stopovers and Step wait for [b]Continue autodrive[/b].
[*] [b]Switching[/b]: the HUD button and trip page share one setting; switching never starts, brakes or retargets.
[/list]
[h3]Arrival[/h3]
{{img:arrive-and-stop.gif}}
[i]Turning off the main road, driving to the destination and stopping by itself.[/i]
[list]
[*] [b]Target on the road[/b]: stopping in the lane beside it counts as arrived.
[*] [b]Target off the road[/b]: if it is within 40 tiles of the road end, you are not towing, and the entrance and the whole paved strip have room for the car, it stops first and then drives in slowly.
[*] [b]Can't get in, not arrived[/b]: at a closed gate, a gap, grass, too little turning room or a timeout, the car stops and keeps the target. Walk there or skip it in MiniMap.
[/list]
[h3]Editing and Go home[/h3]
[list]
[*] [b]Editing[/b]: stop autodrive and the vehicle before changing the current stop or adding a priority target; editing later targets is fine mid-drive.
[*] [b]Go home[/b]: swaps the trip for your MiniMap home.
[list]
[*] Single-target drive: drives there
[*] Parked: only retargets
[*] Multi-stop drive: stop first
[*] No home set: the button is dimmed; pressing it tells you how to set one
[/list]
[/list]
=== 🧰 Driver HUD and voice
[b]Metal theme[/b]
{{img:07-hud-theme-metal-en.jpg}}
[b]Glass theme[/b]
{{img:08-hud-theme-glass-en.jpg}}
[b]Family theme[/b]
{{img:09-hud-theme-family-en.jpg}}
[b]Side-wing theme[/b]
{{img:02-hud-theme-wings-route.jpg}}
[list]
[*] [b]Change the theme[/b]: press the HUD's "Style" button. Seven new dashboards that replace the vanilla one are there too (see "Dashboard styles").
[*] [b]HUD gone?[/b]: collapsing shrinks it to a small badge above the middle of the dashboard; press the ˄ on the badge to expand it. With the side-wing theme, use the arrows on each side.
[*] [b]No panel at all[/b]: it only shows in the driver's seat, and not in a vehicle without an Autopilot Module while the sandbox option "Auto-drive requires an Autopilot Module" is on (default).
[*] [b]Side wings don't fit[/b]: on a narrow screen, or with another mod's short dashboard, the HUD uses the metal top layout and the style button explains why.
[*] [b]Other mods' dashboards[/b]: only the Tesla Collection dashboard is supported (see "Dashboard styles"). Other dashboard mods haven't been checked, so the panels may not line up.
[/list]
[h3]Stop reason[/h3]
[list]
[*] [b]When it shows[/b]: when autodrive is forced to stop and hand back control, the HUD status keeps showing why (e.g. "Stopped: stuck", "Stopped: animal", "Stopped: device") until the next start.
[*] [b]Causes[/b]: stuck, blocked by another player or an animal for too long, area not loading, route lost, too far off the road, destination right nearby but unreachable (e.g. fenced off; shown as "Stopped: end blocked"), trailer can't make a turn or went out of sync, engine off, GPS, Map Watch Positioning Module or Autopilot failure.
[*] [b]Details[/b]: hover the status or the start button for the full reason and how many minutes ago.
[/list]
[h3]Drive timer and time left[/h3]
[list]
[*] [b]Drive timer[/b]: real time, including waits and recovery; resets at the next successful start.
[*] [b]Time left[/b]: about how many real minutes are left to the destination (the next target on a trip). Waits, detours and reroutes recalculate it, and stretches with many zombies can take longer.
[*] [b]Distance left[/b]: hover the time left to see it.
[/list]
[h3]Voice prompts[/h3]
[list]
[*] [b]Who hears it[/b]: only you; arrival is announced only at trip end.
[*] [b]Voices[/b]: Stacy (sweet, default) and Yui (gentle), each also with short, casual lines; plus Classic.
[*] [b]Languages[/b]: Chinese, English, Japanese, Korean, Russian, Spanish, Portuguese (Brazil), Turkish, French, Polish and German; follow the game language or pick one. Classic only speaks Chinese, English and Japanese, and uses English otherwise.
[*] [b]Toggle and volume[/b]: on the HUD. The game's volume sliders don't affect the voice; if it is too quiet, lower the game and engine volume and raise your system volume.
[/list]
[h3]Solo auto-pause[/h3]
[list]
[*] [b]Two options[/b]: after failed recovery, and at stopovers/trip end (default on); it pauses once the car has stopped and the voice ends.
[*] [b]Road end[/b]: reaching a road end that leaves you to walk also pauses under the stopover option.
[*] [b]Never pauses[/b]: ordinary targets, your own stop, multiplayer or split-screen.
[*] [b]After unpausing[/b]: driving never restarts on its own.
[/list]
=== 🧰 Dashboard styles: new dashboards and colors
[b]Modern dashboards[/b]: Twin-ring cockpit, Low strip, Three cards, Split corners, Route command bar
{{img:10-dash-modern-en.jpg}}
[b]Retro dashboards[/b]: '93 gauge cluster, '93 strip dash
{{img:11-dash-retro-en.jpg}}
[h3]Changing the style[/h3]
{{img:12-dash-picker-en.jpg}}
[list]
[*] [b]Open[/b]: press the "Style" button on the HUD to open the "Dashboard style" window, with all 11 styles (the 4 HUD themes plus the 7 new dashboards) as thumbnails.
[*] [b]Preview first[/b]: click a card and the dashboard at the bottom of the screen switches to it so you can see it.
[*] [b]Apply to keep[/b]: only "Apply" keeps it; "Cancel", closing the window, leaving the vehicle or moving to a passenger seat switches back to your previous style.
[*] [b]Controllers[/b]: the picker is mouse-only; on a controller, change "HUD theme" and each dashboard's color on the "Minidoracat Autodrive" page in ESC → Options → Mods.
[/list]
[h3]How the seven new dashboards differ[/h3]
[list]
[*] [b]Replaces the vanilla dashboard[/b]: speed, RPM, fuel, gear and the autodrive controls are all drawn on one dashboard. Switching back to one of the four HUD themes brings the vanilla dashboard back.
[*] [b]Vehicle buttons[/b]: engine, key, door locks, headlights, radio, heater and trunk still work. For a device the vehicle doesn't have, modern dashboards hide the button and retro dashboards cover it with a blank cap.
[*] [b]Collapse[/b]: folds only the autodrive part; speed, fuel and the vehicle buttons stay.
[*] [b]No Autopilot Module[/b]: when the sandbox option "Auto-drive requires an Autopilot Module" is on, a vehicle without one only shows the collapsed form, marked "No AutoDrive module installed".
[*] [b]Size[/b]: follows the game's font size and screen width; "HUD scale" only affects the four HUD themes.
[*] [b]Colors[/b]: click the swatches beside a card in the picker, or change them in the Mods options; each dashboard remembers its own color.
[/list]
[h3]Tesla Collection cars[/h3]
[list]
[*] [b]Still show the FSD card[/b]: not a new dashboard. Opening the charging info card folds the FSD card into a small chip; closing it brings the card back.
[*] [b]Card position[/b]: "FSD card position (Tesla)" offers above the dashboard (default), left, right or Custom; if neither side has room it stays above.
[*] [b]Custom position[/b]: hold the card's empty area or the collapsed chip and drag; it remembers the spot. Dropping it over the dashboard puts it back above.
[*] [b]Hide less of the road[/b]: "FSD card opacity (Tesla)" can be 80% or 60%.
[/list]
=== 🧰 Speed, takeover and sensing
[h3]Speed gears[/h3]
[list]
[*] [b]30 / 50 / 70 km/h[/b]: drive comfortably.
[*] [b]MAX[/b]: corners and dodges faster with later lift-off, capped by vehicle and sandbox limits; safety checks are unchanged.
[*] [b]Units[/b]: for mph and miles, set the units to Imperial in the Mods options or the footer of the style window. The gear buttons then read 19 / 31 / 43; only the display changes, not the driving speed.
[/list]
[h3]Take over anytime[/h3]
[list]
[*] [b]Default[/b]: steering, throttle or brake stops autodrive; the trip is kept.
[*] [b]Controllers[/b]: the left stick, the right trigger (throttle), the left trigger (brake / reverse) or B (handbrake) takes over. Pressing B to close a panel such as your inventory doesn't count; let go and press it again. While you aim a gun, the triggers are for shooting and don't count either.
[*] [b]Auto-resume[/b]: "After manual input" can resume 2 / 3 / 5 / 10 s after letting go, with a HUD countdown.
[*] [b]Far off the route[/b]: if you have driven far off the route by then, autodrive simply ends and keeps the navigation target.
[*] [b]Reading and treating wounds[/b]: while autodrive has the wheel, the driver can read and treat their own wounds; touching the steering, throttle or brake brings back the game's own rules, which normally interrupt it while the car is moving. Manual driving, treating other people and researching recipes follow the game's own rules. Server owners can turn off the sandbox option "Read and treat wounds during auto-drive" (on by default).
[/list]
[h3]U-turn style[/h3]
[list]
[*] [b]Gentle[/b] (default): slows before turning.
[*] [b]Fast[/b]: swings around with momentum.
[*] [b]Starting at an angle[/b]: if the car faces more than about 60° away from the route, it turns in place first, then drives off (not when towing).
[*] [b]No room to turn[/b]: it backs up a little and tries again, up to three times; only if it still can't make room does it make a slow wide turn.
[/list]
[h3]Sensing distance[/h3]
[list]
[*] [b]Base[/b]: 48 / 80 / 120 (default) / 160 / 200 m; the real range is limited by performance and the loaded world.
[*] [b]Real range[/b]: shown in the HUD slowdown tooltip.
[/list]
[h3]Future trajectory[/h3]
{{img:06-autodrive-route-intersection-en.jpg}}
[list]
[*] [b]Colors[/b]: blue for the route, yellow for committed dodges.
[*] [b]Settings[/b]: toggle it and pick Thin / Standard / Thick in the Mods options or MiniMap.
[/list]
=== 🧰 Dodging, recovery and avoidance
[h3]Keep right and dodge[/h3]
[list]
[*] [b]Keep right[/b] (default): so oncoming traffic separates; servers can adjust it or turn it off.
[*] [b]Following[/b]: waits when the vehicle ahead stops briefly or backs up, and passes one that stays parked if there is room.
[*] [b]Ramps[/b]: the car slows before a raised ramp and speeds up once the rear clears it. If you are driving alongside a ramp, it stops slowing for it once you straighten out and have enough clearance.
[*] [b]Far-away traffic[/b] (multiplayer): the server tells autodrive about driven vehicles up to about 300 tiles ahead, so it can keep right or slow down earlier; nothing is shown on your screen (sandbox "Share far-away traffic with auto-drive", on by default).
[*] [b]Obstacles[/b]: passes through a gap, then returns to its lane. If another vehicle blocks the way right after, it stays in the lane it moved to and passes that one too when there is room (not while towing).
[*] [b]Fences[/b]: broken fences and debris that the game itself lets cars through are driven over; fences that actually stop a car are still avoided.
[/list]
[h3]Recovery and rerouting[/h3]
[list]
[*] [b]When stuck[/b]: tries another gap, or reverses after checking behind.
[*] [b]Blocked or tight corner[/b]: if there is no way past on the inside, or less than 30 cm to spare, it stops and looks for a wider way. It creeps around the outside at up to 10 km/h when it fits; if nothing is wider, it goes slowly through the same gap (not while towing).
[*] [b]Blocked right after a corner[/b] (not while towing): it stops before the corner for a second or two to look for a way out, then creeps around if it fits, sometimes past the shoulder. It is checking ahead, not frozen. With no way out it still backs up, reroutes or hands back.
[*] [b]Whole road blocked, shoulders included[/b]: goes around across grass or open ground, driving straight over bushes.
[*] [b]Automatic reroute[/b]: if it still can't pass, it takes a route around the blockage ("Reroute automatically when blocked", can be turned off).
[*] [b]Manual reroute[/b]: when it brakes to a stop for a blockage, a [b]Reroute[/b] button appears on the HUD.
[*] [b]Stuck in a right-angle turn[/b]: before handing back, it searches once more for a route that avoids that turn (not while towing).
[*] [b]Hand back[/b]: when it can't find a way and can't back up anymore, a message tells you to get ready to take over while it keeps trying. It hands back after about 15 seconds only if there is still no way out.
[/list]
[h3]Towing a trailer[/h3]
{{img:tow-trailer-turn.gif}}
[i]Turning right at a junction with a container trailer following behind.[/i]
[list]
[*] [b]Cornering[/b]: the car slows early if the trailer might clip something on the inside. With a long trailer, it takes a wider turn when there’s room. It keeps checking beside the trailer even after the car has made the turn.
[*] [b]Trees or parked cars at a bend[/b]: it keeps going only when both the vehicle and the trailer fit. If it would clip something on the inside, it pauses before the bend and takes a tighter line for that bend only; if that doesn't fit either, it stops there. Trailers 10 m or longer stop and wait at such bends.
[*] [b]Reversing[/b]: steers while backing up to keep the trailer in line; it won't reverse once the trailer is already folded too far.
[*] [b]Turns a trailer can't make[/b]: with "Reroute automatically when blocked" on, it takes a route around such a turn right at the start; with no alternative it stops before the turn and hands back control.
[/list]
[h3]Re-hitching a trailer that drops out of sync (multiplayer)[/h3]
[list]
[*] [b]What happens[/b]: in multiplayer the trailer sometimes vanishes from your screen because of a sync glitch, while on the server it is still there and still hitched.
[*] [b]Re-hitch[/b]: the car stops, waits for the trailer to reappear, then backs up to hitch it again. If the car tilts while reversing, it waits until it’s upright before continuing. Once hitched, it resumes the trip. Towing another car works the same way.
[*] [b]When it hands back instead[/b]: semi-trailers, or when the trailer doesn't come back in time, the car can't line up, or something is behind it. The status shows "Trailer out of sync"; back up next to the trailer yourself and it hitches again once it reappears, then start autodrive again.
[/list]
[h3]Edge sideways when boxed in (experimental)[/h3]
[list]
[*] [b]Turn it on[/b]: off by default; in the Mods options or MiniMap settings.
[*] [b]What it does[/b]: when blocked both ahead and behind and unable to back up, it first eases sideways toward whichever side has room, then backs out.
[*] [b]Not used[/b]: when towing or during a U-turn.
[/list]
[h3]Zombies, corpses and other players[/h3]
[list]
[*] [b]Avoid zombies and corpses[/b] (default on): dodges when there is a safe gap. Without one it slows down according to the slowdown settings but does not stop, so it may hit them.
[*] [b]Other players[/b] (multiplayer): steers around players walking on the road; with no room it stops and waits, and hands back control after too long.
[*] [b]Someone walking into the lane[/b] (multiplayer): the car stops early for them. If they stop again after a few steps close to the car, it still stops first and then drives on, which costs about 2 to 5 seconds. Someone who steps out within about 7 meters of the front may still get bumped, so keep an eye on the road.
[/list]
[h3]Avoid animals (player option)[/h3]
[list]
[*] [b]Where[/b]: "Avoid animals" in the Mods options or MiniMap settings.
[*] [b]Levels[/b]: Off / Large animals (default) / All animals; selected animals are dodged at the current speed through a gap beside them.
[*] [b]HUD Animals button[/b]: switches between Off and the level you last used.
[*] [b]Large[/b]: deer, sheep, pigs, cows and the like, plus grown-up young. Chickens, rabbits and turkeys count as small.
[/list]
[h3]Animal slowdown (server)[/h3]
Sandbox option "Animal slowdown": Off / Large animals / All animals, default Large. Selected animals are protected:
[list]
[*] [b]Not covered by "Avoid animals"[/b]: slows down and steers around gently.
[*] [b]Road truly blocked[/b]: stops and waits; after a long wait it creeps past at walking speed (no vehicle damage, but the animal can still be hurt); if the animal never moves, it hands back control.
[*] [b]Towing[/b]: with "Large animals" selected, small animals are protected too.
[/list]
Animals selected by neither are ignored.
=== 🧰 Summon: call your car from outside
[list]
[*] [b]How[/b]: stand outside and use a compatible mod's phone app.
[*] [b]Which vehicles[/b]: parked, with nobody inside, and neither towing nor being towed. By default it needs an Autopilot Module.
[*] [b]Range[/b] (singleplayer and multiplayer): the vehicle and the spot you pick must both be within 64 tiles of you. The sandbox option "Summon range (tiles)" goes from 0 to 64, and 0 turns summoning off; screens smaller than 1920x1080 reach less far.
[*] [b]Come to me[/b]: drives to you and parks beside you, following you if you walk.
[*] [b]Go to a spot[/b]: drives to near the point you pick on the map.
[*] [b]Forward / Reverse[/b]: creeps straight ahead or back at 5 km/h for up to 12 meters, for getting in and out of parking spots.
[/list]
[h3]How it drives[/h3]
[list]
[*] [b]Speed[/b]: up to 30 km/h, slowing down before it stops.
[*] [b]Route[/b]: drives straight over when close, follows roads when farther. If only Forward / Reverse works, update MiniMap.
[*] [b]Zombies[/b]: steers around them when it can, otherwise pushes through below 4 km/h and stops if that takes too long.
[*] [b]Engine off[/b]: the app can start it for you if the vehicle battery is above 10%; when the summon ends, an engine it started is switched off again (not if someone is inside).
[*] [b]Power and fuel[/b]: charged like Autodrive; when navigating with the vehicle's GPS, that vehicle pays.
[/list]
[h3]When it stops[/h3]
[list]
[*] [b]Blocked[/b]: a person, animal, wall or another vehicle in the way.
[*] [b]Someone else's safehouse[/b]: it stops outside a safehouse you can't enter, and Go to a spot inside one won't start. A car already parked inside can still be called out.
[*] [b]Someone gets in[/b]: someone takes a seat in it, or you get into another vehicle.
[*] [b]Too far or offline[/b]: you leave the summon range or disconnect.
[*] [b]Vehicle state[/b]: engine off, battery dead or the Autopilot Module removed.
[*] [b]Tells you why[/b]: the app shows the reason when it stops.
[/list]
[h3]Multiplayer[/h3]
[list]
[*] [b]Only the summoner controls it[/b]: only the player who summoned can stop or keep the summon going; if they disconnect, a nearby player takes over until the car stops.
[*] [b]Split screen[/b]: only the first player can summon.
[/list]
=== ⚙️ Settings, power & fuel, server diagnostics
[h3]Settings screens[/h3]
Autodrive's categories in MiniMap's Map Display Settings ("Autodrive: Driving", "Voice & pauses", "Display", "Diagnostics"):
{{img:04-minimap-autodrive-settings.jpg}}
The "Minidoracat AutoDrive" sandbox page:
{{img:03-autodrive-sandbox-settings-en.jpg}}
[h3]Power and fuel[/h3]
Separate 0–500% power and extra-fuel settings for GPS and autodrive (default 50%); they stack.
[table]
[tr][th]Device[/th][th]Extra fuel at the default 50%[/th][th]At 100%[/th][/tr]
[tr][td]GPS (navigating)[/td][td]2.5%[/td][td]5%[/td][/tr]
[tr][td]Autodrive[/td][td]12.5%[/td][td]25%[/td][/tr]
[tr][td]Both together[/td][td]15% total[/td][td]30% total[/td][/tr]
[/table]
[list]
[*] [b]Bends and detours cost no extra fuel[/b]: slowing for bends or obstacles burns no more than driving yourself.
[*] [b]Engine running[/b]: still charges the battery on net.
[*] [b]Engine off[/b]: while navigating from the driver's seat, an installed GPS drains the car battery (about 1.4% per in-game day by default); a carried GPS only drains its own battery, about 5.6 in-game hours while navigating by default.
[/list]
[h3]Server diagnostics[/h3]
[list]
[*] [b]Option[/b]: server option, off by default.
[*] [b]What is sent[/b]: on problems, a short driving-data clip and a per-drive summary go to the server to improve autodrive; nothing is written to players' disks.
[*] [b]Opt out[/b]: players can untick "Help improve auto-drive (share diagnostics with this server)".
[/list]
=== ⚠️ Mod maps and roads
[list]
[*] [b]Road network[/b]: AutoDrive follows MiniMap's navigation network; map images provide no routes.
[*] [b]Added or changed roads[/b]: need correct road data from the map or patch author.
[*] [b]MiniMap custom roads[/b]: roads you draw in MiniMap work too, driven by their width and surface.
[*] [b]Maps with author road data[/b]: [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817840392]MOD Maps supported map list[/url]
[*] [b]Road navigation and author requirements[/b]: [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3817841972]MiniMap Guide: Features, Navigation & Road Data[/url]
[/list]
[h3]Wrong road data[/h3]
[list]
[*] Offsets, gaps or bends across grass cause off-road routes, detours, refusal to start or driving problems.
[*] AutoDrive cannot build roads from images or fix misplaced, missing or disconnected data.
[/list]
[h3]Test scope[/h3]
[list]
[*] [b]Multiplayer only[/b]: mod-map testing is multiplayer only; it is not singleplayer certification or a guarantee for every road.
[*] [b]Testing a new map[/b]: test short routes within one map before bends and cross-map links.
[/list]
=== ❓ FAQ
[h3]Does stopping autodrive brake?[/h3]
[list]
[*] No. It only hands back the wheel; brake yourself.
[/list]
[h3]Why is it slow or uneven?[/h3]
[list]
[*] Click CRUISE LIMIT on the HUD to open Speed info; "Main reason" shows what is holding speed down.
[*] [b]Common causes[/b]:
[list]
[*] The car is already at its own top speed: "Main reason" says "already at the vehicle's top speed", and changing gear will not make it faster; use a faster vehicle
[*] 30/50/70 corner more gently than MAX; use MAX for speed
[*] At very low FPS the HUD shows "Low FPS: slower" (raise FPS)
[*] Towing corners slower
[*] Turn off the HUD Zombies / Corpses buttons to stop slowing for them (it drives through if it can't dodge). If a button doesn't respond, the server has locked that slowdown policy in the sandbox
[/list]
[/list]
[h3]Refuses to start?[/h3]
[list]
[*] Sit in the driver's seat with the engine running, the car at a standstill, the Autopilot Module installed and a destination set (if the sandbox requires a GPS, see "GPS requirement").
[*] [b]"Too far from the road"[/b]: autodrive won't cross open ground to reach a road more than 20 m away. Drive onto a road yourself, then start. If you're already on a road, set the destination near that road.
[*] [b]"The charge cable is still plugged in"[/b]: unplug a Tesla Collection car before starting autodrive.
[*] Vehicles lacking reliable body-size data refuse with a notice.
[/list]
[h3]Motorcycles or bicycles?[/h3]
[list]
[*] [b]Motorcycle mods[/b]: can autodrive (tested with the Autotsar Motor Club Harley and BMW).
[*] [b]Bicycles[/b]: no engine or battery, so they cannot autodrive.
[/list]
[h3]Tanks and other military vehicle mods?[/h3]
[list]
[*] Yes. Tested with RKC's Abrams tank (A1, A2) and Bradley IFV. On very narrow roads they may lightly touch a roadside object at the corner, then back up and carry on.
[*] Read the vehicle's driver's manual first (or the server turns off Trucksmith's "Driving needs the driver's manual" sandbox option); otherwise they won't move even by hand.
[*] Vehicles wider than 4 meters can't autodrive; pressing Start shows the body-data notice.
[/list]
[h3]Tow-assist mods?[/h3]
[list]
[*] Ultimate Towing and Effortless Towing work. Their extra push is skipped while AutoDrive is driving and works as usual once you take over or stop AutoDrive. Other tow-assist mods haven't been checked.
[*] If the steering doesn't respond under AutoDrive, report it with Telemetry (see "Feedback").
[/list]
[h3]One map mod fails?[/h3]
[list]
[*] Update all series mods and restart, then check road data with the map author.
[*] Still failing? Use the road report form under "Feedback".
[/list]
[h3]Not resumed after loading?[/h3]
[list]
[*] By design, re-entering a save never resumes autodrive.
[/list]
=== 💬 Feedback
[list]
[*] [b][url=https://github.com/Minidoracat/MinidoracatAutoDriveFor42/issues/new?template=road-data.yml]Road / route data[/url][/b]: off-road routes, gaps, detours.
[list]
[*] Attach [b]a route screenshot with coordinates + coordinates as text[/b]
[*] [b]No Telemetry[/b]
[/list]
[*] [b][url=https://github.com/Minidoracat/MinidoracatAutoDriveFor42/issues/new/choose]Vehicle control[/url][/b]: correct route but the car veers, sticks or slows oddly.
[list]
[*] Attach Telemetry (steps below)
[*] "Report a navigation problem (copy link)" in settings copies this link
[/list]
[*] [b][url=https://discord.gg/Gur2V67]Discord[/url][/b]
[/list]
[h3]Telemetry[/h3]
[olist]
[*] On the "Minidoracat Autodrive" page in ESC → Options → Mods (or MiniMap gear → "Autodrive: Diagnostics"), enable "Export autodrive diagnostic log" (off by default; applies from the next drive)
[*] Reproduce the problem
[*] Press "Export diagnostics (one file)" on the same page. In the report form, add an attachment under "Diagnostics file". Paste the copied path into the file name box and click Open to attach the .txt file. Don't paste the path into the public issue body: it contains your computer account name.
[/olist]
[list]
[*] [b]Older drives[/b]: press "Copy log folder path". In Telemetry/, check the time and drive ID in each header and zip only the parts of that drive; exported files are in Export/.
[*] [b]Where the logs are[/b]: mod_storage/minidoracatautodrivefor42/MinidoracatAutoDrive/ in your Zomboid folder; logs left by older versions are in Lua/MinidoracatAutoDrive/.
[*] [b]Before a screenshot[/b]: turn on "Show diagnostic line" (off by default) on the same page to show the speed-limit reason, speeds and AutoDrive state above the HUD.
[*] [b]What logs hold[/b]: coordinates, timestamps and your mod list; no account, Steam ID or IP.
[*] [b]Public[/b]: attachments are public.
[*] [b]Over 25 MB[/b]: split the files for that drive into ZIPs smaller than 25 MB each.
[/list]
[b]Server admins[/b]: before upgrading, back up the Uploads/ folder in each of those two locations in the server's Zomboid folder separately. If you see "upload storage paused", only diagnostic collection has stopped; autodrive still works. To start collecting again:
[olist]
[*] Stop the server and back up the Uploads folder in both locations.
[*] Move the whole Uploads folder out of the mod_storage location. Do not just delete the files inside it, and do not leave an empty Uploads folder.
[*] Start the server. It continues from the older location, or starts fresh if there is nothing there. Records you moved away can only be read from your backup.
[*] Wait until a player who shares diagnostics finishes one autodrive trip, then check the server log. Nothing is checked at startup.
[*] If it is still paused, stop the server and move the Uploads folder out of both locations. Collection then starts fresh.
[/olist]
Do not delete the state file or overwrite the new folder with the old one.
