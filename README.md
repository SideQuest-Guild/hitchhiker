# Hitchhiker

A World of Warcraft: Forever addon for rides between players. Ask for a ride to anywhere, and every Hitchhiker
driver who's on duty gets a popup. The first to take it comes to you, carries you there, and you pay them
yourself by trade when you arrive. Tips are welcome.

Hitchhiker is peer to peer. It never holds gold and takes no cut: the fare goes straight from rider to driver.

![Asking for a ride in the Rideshare dark look](curseforge/screenshots/ride-tab-dark.png)

![Waiting for a driver, in the Classic look](curseforge/screenshots/finding-driver-classic.png)

## Riding

1. Open the window (`/hh`, the minimap button, or the addon list on the minimap) on the **Ride** tab.
2. **Where to:** ctrl-click the world map where you're going and press **Use map pin**. Type over the place to
   give it your own name ("the bank"); the pin stays where you put it.
3. **Fare:** at least the trip's minimum, which grows with the distance (see **Fares**). The box shows the
   minimum, and an empty box pays exactly that. Type more to tip up front. Next to it: how far, and about how
   long the trip takes.
4. **Ask for a ride** (**Request ride** in the Rideshare looks). Your pickup is where you stand. The request goes
   out for 10 minutes, repeated every 45 seconds so drivers who come on duty late still see it.

A **ride card** then shows what's happening, with the buttons for the next step:

- **Matched:** a driver took it and is coming: "Your driver arrives in 3 min", and how many yards away they are.
  Their copy of Hitchhiker works out the time and sends it again every 20 seconds as they get closer. They'll
  invite you to a group, and the world map shows where they are.
- **At your pickup:** get on their mount (a two-seat mount), or press **Follow your driver**. That button only
  shows while your driver is in your group.
- **Riding:** on the way, with the time left to the destination.
- **Dropped off:** press **Pay**. Hitchhiker opens a trade with your driver and puts buttons over the trade
  window: **Fare**, **+10% tip** and **+20% tip** fill in the gold. You press the game's Trade button yourself.

You can pay before you set off, too, if your driver asks. Every trade with your driver during the ride counts
toward the fare.

## Driving

1. On the **Drive** tab, tick **I'm driving**. Each new request pops up with the fare, the rider, the pickup
   (how far, and how long it'd take you to get there) and the destination (how long the trip is), and 30
   seconds to **Accept** (or decline), with a sound and a taskbar flash (you can turn those off). **Map** shows
   the pickup, the destination and the route between them on the world map.
2. Filters: requests from your own faction only (or tick **Show the other faction's requests too**), and an
   optional minimum fare of your own on top of the trip's minimum.
3. The list on the Drive tab shows every open request with how far the pickup is; **Take it** works there too.
   Hover a row for the details; click it to see it on the map.

When you accept, the rider's addon picks the first driver who answered. If someone beat you to it, the ride card
says so. Once it's yours, an arrow and a line on the world map lead you to the pickup, then to the destination
once the rider is aboard (**Arrow and map line** on the Settings tab turns them off):

- **Invite** puts the rider in your group, **Guide me** puts the arrow back on the pickup, and **I'm here**
  tells the rider you've arrived.
- **Rider aboard** once they're on your mount or following you.
- **Dropped off** when you're there. The ride finishes by itself once the rider has paid the fare by trade, or
  press **Finish**.

## Fares

Every trip has a minimum fare: **10 silver, plus 1 silver per 200 yards** in a straight line from pickup to
destination, rounded up to the silver. A trip to another continent is 10 silver plus a flat **50 silver**. Every
copy of Hitchhiker works the minimum out the same way from the request's two places, so a request asking less
never reaches a driver. Riders can always offer more.

| Trip | Distance | Minimum |
|---|---|---|
| Stormwind to Goldshire | 780 yd | 14s |
| Stormwind to Sentinel Hill | 1,870 yd | 20s |
| Stormwind to Darkshire | 2,420 yd | 23s |
| Stormwind to Ironforge | 4,340 yd | 32s |
| Stormwind to Darnassus | another continent | 60s |

## Travel times

Times are the quicker of two guesses, from wherever the one asking stands:

- **Straight there at your best speed:** flying where you can fly, else your mount, else running, with Aspect of
  the Cheetah, Travel Form or Ghost Wolf if you know them. Hitchhiker learns your real speeds as you play.
- **[Polestar](https://github.com/fitzforge/polestar)'s route planner,** when you have Polestar installed: it
  knows the flight paths you've learned, boats and zeppelins, and your Hearthstone. With Polestar, the driver's
  arrow and map line are Polestar's own, routed the way it would walk you there.

Without Polestar, Hitchhiker draws its own arrow and a straight line on the map.

## Ratings, reports and blocking

After every ride you rate it 1 to 5 stars, or **Report a problem**: a driver who never came, a rider who didn't
pay, someone rude. A report blocks that player (their requests and offers never reach you again) and gives you
the ride's log to copy: who, where, every step with its time, and what was paid.

Hitchhiker can't move gold back, because it never holds any. For a scam or harassment, also use the game's own
Report (right-click their name).

### Public ratings

Like a rideshare app, every driver and rider has a public rating: **"4.8 stars from 23, 1 report"**. Drivers see
the rider's rating on each request, and riders see their driver's once matched. It's made from everyone's stars
and reports after their rides with that player, plus your own rides with them ("you: 3 rides, 5.0").

- **One say per player:** each player counts once toward someone's rating (their newest ride with them), however
  many times they rode together.
- **Only real rides count:** every copy keeps a receipt of each ride it was in. A rating naming a ride you never
  had with that player is publicly denied by your copy, and every copy drops it.
- **Payments are checked from both sides:** each copy records the gold it saw change hands in the trade. When a
  driver reports "didn't pay", the rider's copy's own record of that ride is right there to compare.
- **Your block list and your notes stay yours.** Blocking someone hides them from you only.

Hitchhiker has no server, so ratings travel between players' copies: when a player asks for a ride, those who've
ridden with them answer with what they said. A copy that's been offline for a while catches up as it hears them.
Someone with several paid accounts could still rate themselves; free trial accounts can't send addon messages, so
they can't vote.

### Bans

Hitchhiker's admins can ban a player who scams or harasses people. A banned player's requests, offers and
ratings are ignored by every copy, and their name shows **BANNED** to anyone who still sees it. Bans come from the
admin characters only (the game vouches for who sent each message) and also ship with every update.

The **History** tab lists your last 200 rides, with **Rate**, **Report**, **Copy log** and **Block**/**Unblock**.

## Looks

On the **Settings** tab, pick how Hitchhiker looks, then press **Reload to apply**:

- **Classic:** the game's own frames and fonts.
- **Rideshare:** like a rideshare app: white sheets, black type and buttons, a blue Accept on ride requests.
- **Rideshare dark:** the same in dark mode.

The Settings tab also hides or shows the minimap button. Left-click it for the window, right-click for Settings.

## Commands

- `/hh` or `/hitchhiker`: the window
- `/hh drive`: driving on or off
- `/hh cancel`: call off your ride
- `/hh unblock First Surname`: unblock a player

## How it works

- Requests go out as hidden addon messages on a custom chat channel, `HitchhikerRides`, which Hitchhiker joins a
  few seconds after you log in and takes out of your chat windows. If that channel is locked, every copy moves to
  `HitchhikerRides2`, then `HitchhikerRides3`. It always takes the last channel number, so General stays `/1` and
  Trade `/2`, and it's a temporary channel: the game doesn't rejoin it on its own next time you log in.
- Everything between a rider and their driver goes by hidden addon whispers.
- Rider and driver need versions of Hitchhiker that speak the same message format. When the format changes (as
  it did when travel times were added), older copies stop seeing newer requests until they update.
- A player who sends more than 8 messages in 10 seconds is ignored for the rest of that window.
- Place names from other players are cleaned before they're shown, so nobody can slip links or textures into
  your window.

## What no addon can do

- **Follow on its own.** The game only follows on a click or key press, so you press Follow. The button can't
  change during a fight; it catches up after.
- **Accept a trade.** You and your driver each press the game's Trade button.
- **Carry you.** Two-seat mounts are the driver's; Hitchhiker only coordinates.

## Support Hitchhiker

Hitchhiker is free and stays free, with no paid features. If it got you somewhere, you can mail a tip in game to
**Sir Escrow** (Alliance) or **Overlord Escrow** (Horde). Entirely optional; it changes nothing in the addon.

## Credits

The Rideshare looks use [Inter](https://rsms.me/inter/) by Rasmus Andersson (SIL Open Font License 1.1,
`Hitchhiker/Media/Inter-LICENSE.txt`). The minimap button is LibDBIcon-1.0 with LibDataBroker-1.1.

## Install

Copy `Hitchhiker/` into `_forever_/Interface/AddOns/`.

## Develop

```sh
luajit tests/run_tests.lua
luacheck Hitchhiker tests
```
