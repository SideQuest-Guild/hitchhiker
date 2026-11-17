# Hitchhiker

A World of Warcraft: Forever addon for rides between players. Ask for a ride to anywhere, and every Hitchhiker
driver who's on duty gets a popup. The first to take it comes to you, carries you there, and you pay them
yourself by trade when you arrive. Tips are welcome.

Hitchhiker is peer to peer. It never holds gold and takes no cut: the fare goes straight from rider to driver.

## Riding

1. Open the window (`/hh`, the minimap button, or the addon list on the minimap) on the **Ride** tab.
2. **Where to:** type a place, or put a pin on the world map (ctrl-click) and press **Use map pin**. A pin gives
   your driver the game's waypoint arrow to it.
3. **Fare:** what you'll pay, in gold (`25`, `2.5`, `1g 50s`, or `0` for a free ride). You can't ask for more
   than you have.
4. **Ask for a ride** (**Request ride** in the Rideshare looks). Your pickup is where you stand. The request goes
   out for 10 minutes, repeated every 45 seconds so drivers who come on duty late still see it.

A **ride card** then shows what's happening, with the buttons for the next step:

- **Matched:** a driver took it and is coming. They'll invite you to a group.
- **At your pickup:** get on their mount (a two-seat mount), or press **Follow your driver**. That button only
  shows while your driver is in your group.
- **Riding:** on the way.
- **Dropped off:** press **Pay**. Hitchhiker opens a trade with your driver and puts buttons over the trade
  window: **Fare**, **+10% tip** and **+20% tip** fill in the gold. You press the game's Trade button yourself.

You can pay before you set off, too, if your driver asks. Every trade with your driver during the ride counts
toward the fare.

## Driving

1. On the **Drive** tab, tick **I'm driving**. Each new request pops up with the fare, the rider, the pickup and
   the destination, and 30 seconds to **Accept** (or decline), with a sound and a taskbar flash (you can turn
   those off).
2. Filters: requests from your own faction only (or tick **Show the other faction's requests too**), and an
   optional minimum fare.
3. The list on the Drive tab shows every open request; **Take it** works there too. Hover a row for the details.

When you accept, the rider's addon picks the first driver who answered. If someone beat you to it, the ride card
says so. Once it's yours:

- **Invite** puts the rider in your group, **Guide me** puts the game's waypoint arrow on the pickup, and
  **I'm here** tells the rider you've arrived.
- **Rider aboard** once they're on your mount or following you, then **Guide me** to the destination.
- **Dropped off** when you're there. The ride finishes by itself once the rider has paid the fare by trade, or
  press **Finish**.

## Ratings, reports and blocking

After every ride you rate it 1 to 5 stars, or **Report a problem**: a driver who never came, a rider who didn't
pay, someone rude. A report blocks that player (their requests and offers never reach you again) and gives you
the ride's log to copy: who, where, every step with its time, and what was paid.

Hitchhiker can't move gold back, because it never holds any. For a scam or harassment, also use the game's own
Report (right-click their name).

Your ratings, reports and blocklist are yours alone. Nothing is shared with other players, so nobody can fake or
pile on a rating. When a request or offer comes from someone you've ridden with, you see what you thought of
them last time ("3 rides, 4.7 stars").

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
  `HitchhikerRides2`, then `HitchhikerRides3`.
- Everything between a rider and their driver goes by hidden addon whispers.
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
