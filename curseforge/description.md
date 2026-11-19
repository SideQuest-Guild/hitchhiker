# Hitchhiker

**Rides between players for World of Warcraft: Forever.** Need to get somewhere? Ask for a ride, and every Hitchhiker driver on duty gets a popup. The first to accept comes to you and carries you there, and you pay them yourself by trade when you arrive.

Hitchhiker is peer to peer. It never holds gold and takes no cut: the fare goes straight from rider to driver.

## Features

- **Ask for a ride in three clicks:** put a pin on the world map, check the fare, press **Request ride**.
- **Driver popups** with the fare, the rider, how far the pickup is and how long it takes you to get there, and 30 seconds to accept.
- **Live arrival times:** riders see "Your driver arrives in 3 min" and where their driver is on the world map, updated as they get closer.
- **An arrow and a map line** lead the driver to the pickup, then to the destination. With [Polestar](https://github.com/fitzforge/polestar) installed, Polestar's own arrow and routes take over, counting flight paths, boats and your Hearthstone.
- **Fair, distance-based fares:** 10 silver plus 1 silver per 200 yards. Riders can always offer more.
- **Pay in one click:** **Pay** opens a trade with your driver, with **Fare**, **+10% tip** and **+20% tip** buttons.
- **Follow your driver** with one button, shown only while your driver is in your group.
- **Public ratings like a rideshare app:** "4.8 stars from 23, 1 report" on every request and every driver, built from everyone's rides with that player. Only real rides count, and both sides' copies record what was paid.
- **Three looks:** Classic (the game's own frames), Rideshare (clean white, like a rideshare app) and Rideshare dark.
- A minimap button, the addon compartment, and `/hh`.

## Riding

1. Open Hitchhiker (`/hh` or the minimap button) on the **Ride** tab.
2. **Where to:** ctrl-click the world map where you're going and press **Use map pin**. Type over it to name the place ("the bank").
3. **Fare:** the box shows the trip's minimum, and an empty box pays exactly that. Type more to tip up front.
4. Press **Request ride**. Your pickup is where you stand. The request stays up for 10 minutes.

A ride card then follows the ride: your driver's arrival time, then **Follow your driver** once they've invited you, then **Pay** when you're dropped off.

## Driving

1. On the **Drive** tab, tick **I'm driving**.
2. Each new request pops up with the fare, the pickup (how far, and how long for you) and the trip. **Map** shows the route on the world map.
3. Press **Accept**. If another driver was quicker, the card says so.
4. Follow the arrow to the pickup, then press **Invite**, **I'm here**, **Rider aboard** and **Dropped off** as you go. The ride finishes once the rider has paid.

You can show only your own faction's requests (the default) or both, and set a minimum fare of your own.

## Fares

Every trip has a minimum fare: **10 silver, plus 1 silver per 200 yards** in a straight line from pickup to destination. A trip to another continent is a flat **60 silver**.

| Trip | Minimum |
|---|---|
| Stormwind to Goldshire | 14s |
| Stormwind to Sentinel Hill | 20s |
| Stormwind to Darkshire | 23s |
| Stormwind to Ironforge | 32s |
| Another continent | 60s |

Every copy of Hitchhiker works out the minimum the same way, so a request asking less never reaches a driver.

## Safety

- After every ride you rate it 1 to 5 stars, or **Report a problem**. A report blocks that player for you and gives you the ride's log to copy: who, where, every step with its time, and what was paid.
- Your stars and reports become part of that player's public rating. Each player counts once, and a rating naming a ride that never happened is denied by the rated player's own copy and dropped everywhere.
- Each copy records the gold it saw change hands, so a "didn't pay" report can be checked against the other side's own record.
- Hitchhiker's admins can ban scammers and harassers: a banned player's requests, offers and ratings are ignored by every copy.
- Hitchhiker never moves gold by itself and can't take gold back. For a scam or harassment, also use the game's own Report.

## Good to know

- Requests travel as hidden addon messages on a channel Hitchhiker keeps out of your chat windows. It always takes the last channel number, so General stays `/1`.
- Both players need Hitchhiker, and versions that speak the same message format. Keep it updated.
- The game only follows on a click, so you press **Follow** yourself, and it can't change in a fight. Trades need both players to press the game's Trade button.
- Trial accounts can't send addon messages, so they can't ride or drive.

## Commands

- `/hh` or `/hitchhiker`: the window
- `/hh drive`: driving on or off
- `/hh cancel`: call off your ride
- `/hh unblock First Surname`: unblock a player

## Support Hitchhiker

Hitchhiker is free and stays free, with no paid features. If it got you somewhere, you can mail a tip in game to **Sir Escrow** (Alliance) or **Overlord Escrow** (Horde). Entirely optional; it changes nothing in the addon.

## Credits

The Rideshare looks use [Inter](https://rsms.me/inter/) by Rasmus Andersson (SIL Open Font License 1.1). The minimap button is LibDBIcon-1.0 with LibDataBroker-1.1. Source and issues: [github.com/SideQuest-Guild/hitchhiker](https://github.com/SideQuest-Guild/hitchhiker).
