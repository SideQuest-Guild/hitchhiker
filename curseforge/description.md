# Hitchhiker

**Every way to get there, in one window.** Say where you're going, and Hitchhiker puts a **ride** from a driver, a **portal** from a Mage and a **summon** from a Warlock side by side, with the price and the time of each. Pick one, and the first player on duty to take it gets you there. You pay them yourself by trade.

Hitchhiker is peer to peer. It never holds gold and takes no cut: the fare goes straight to the player who got you there.

## Features

- **Compare a ride, a portal and a summon** by price and door-to-door time, with who's on duty for each, their ratings and how fast they usually are.
- **And with going yourself:** flight paths you know, boats, zeppelins and the tram, with the cost and every step. No other addon needed.
- **Search for anywhere:** cities, zones, flight points and dungeons as you type, or a pin on the world map.
- **Available now:** everywhere someone can take you this minute, by continent, city and zone, with prices. Then choose who: their price, usual time, trips done and helpers, with your route on the map and your favourites first.
- **On the world map and the flight map:** markers with prices wherever someone can take you, on every map up to all of Azeroth. Click one to book it on the spot, or compare a summon with the flight at the flight master. A button on the map turns them off.
- **Food and water, delivered:** order up to six stacks, and a Mage conjures them for your level and brings them to you.
- **Finds sellers without Hitchhiker too:** Mages and Warlocks advertising in chat, and Wuber's Warlocks and Mages. Wuber's summons, food and water are booked with one click and show on your ride card; sellers in chat get a whisper ready to send, in words other Mage addons understand. One switch turns them all off, and each has its own.
- **Drivers on other layers:** Hitchhiker players tell each other who's on duty, and each one is asked before being listed.
- **A ride card that moves:** the route fills in as your driver gets closer. For a portal or a summon it curls into a ring, fills as the spell comes together, opens, and counts down the seconds you have.
- **One big button for every step:** invite, conjure, cast, drop off. It always says what it does. For Mages and Warlocks it targets the rider and casts the right spell on your click, and the card moves on by itself when the rider lands.
- **A line of riders:** accept up to three more while you're busy. They know how many are before them, and the next one starts by itself.
- **What driving earns you:** today, this week, per hour on duty, and your best hours.
- **Customers from chat:** people asking in chat for what you sell are listed with a whisper ready, and **Advertise in chat** writes your line. You always press Enter yourself.
- **Popups on duty** with the fare, the rider, how far the pickup is and how long it takes you to get there, and 30 seconds to accept. You only see requests you can do.
- **Live arrival times:** riders see "Your driver arrives in 3 min" and where their driver is on the world map, updated as they get closer.
- **An arrow all the way:** for the driver to the pickup and the destination, and for you when you go on your own, stop by stop: the flight master, the dock, the door. It uses [Polestar](https://github.com/fitzforge/polestar)'s arrow and routes when you have it, then TomTom's (Questie's too), then its own.
- **A sound when it matters:** someone took your request, or someone outside Hitchhiker sells what you asked for.
- **Your price, or a fair one:** Mages and Warlocks name theirs. Rides pay at least 10 silver plus 1 silver per 200 yards.
- **Paying without mistakes:** **Pay** opens the trade, and a strip under it says what to type, counts it as you go, and warns you about a typo or the wrong player.
- **Follow your driver** with one button, shown only while your driver is in your group.
- **Public ratings like a rideshare app:** "4.8 stars from 23, 1 report" on every request and every driver, built from everyone's rides with that player. Only real rides count, and both sides' copies record what was paid.
- **Three looks:** Classic (the game's own frames), Rideshare (clean white, like a rideshare app) and Rideshare dark.
- A minimap button, the addon compartment, and `/hh`.

## Getting somewhere

1. Open Hitchhiker (`/hh` or the minimap button) on the **Ride** tab.
2. **Where to?** Type a place and pick it, or put a pin on the world map and press **Map pin**.
3. **Choose a ride:** someone who's there now, or everyone on Hitchhiker at a price you name.
4. Press the big button: **Book** or **Request**. A request stays up for 10 minutes.

- **Ride:** your driver invites you, comes to you and carries you. Pay when you arrive.
- **Portal:** a Mage comes to you. Pay, then click the portal.
- **Summon:** stay where you are. A Warlock at your destination summons you, with two helpers. Pay when you land.
- **Food and water:** choose how many stacks. A Mage brings them to you and trades them for the fare.

## On duty

1. On the **Drive** tab, turn on **On duty** and choose what you offer and from how much.
2. Each request you can do pops up with the fare, the pickup and the trip. Press **Accept**. If somebody was quicker, Hitchhiker says so.
3. Follow the card: it has the next button for a driver, a Mage or a Warlock. The trip finishes once the rider is there and has paid.

You can show only your own faction's requests (the default) or both.

## Fares

A portal or a summon pays at least **30 silver**, and food and water at least **5 silver a stack**. A ride pays at least **10 silver, plus 1 silver per 200 yards** in a straight line from pickup to destination, or a flat **60 silver** to another continent.

| Ride | Minimum |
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
- Both players need Hitchhiker, and versions that speak the same message format. Keep it updated. Wuber's Warlocks and Mages are the exception: they're booked through their own addon. Sellers in chat are whispered, with no ride card. Neither is rated.
- To hear Wuber's people it joins the hidden channel they announce themselves on, only to listen. While you're looking, it also asks the Warlocks it knows of by hidden whisper, which finds them on every layer. Booking one is a hidden message to that player alone. You don't need Wuber for any of this, and you can turn it off.
- The game only follows, casts and trades on your own clicks: you press **Follow** or the cast button yourself, type the gold yourself, and both press Trade. Those buttons can't change in a fight.
- While you're on duty, other Hitchhiker players see what you offer, your prices and where you are.
- Trial accounts can't send addon messages, so they can't ride or drive.

## Commands

- `/hh` or `/hitchhiker`: the window
- `/hh to Booty Bay`: the ways to get there
- `/hh food`: order food and water
- `/hh drive`: on or off duty
- `/hh stop`: stop the arrow
- `/hh cancel`: call off your ride
- `/hh unblock First Surname`: unblock a player

## Support Hitchhiker

Hitchhiker is free and stays free, with no paid features. If it got you somewhere, you can mail a tip in game to **Sir Escrow** (Alliance) or **Overlord Escrow** (Horde). Entirely optional; it changes nothing in the addon.

## Credits

The Rideshare looks use [Inter](https://rsms.me/inter/) by Rasmus Andersson (SIL Open Font License 1.1). The minimap button is LibDBIcon-1.0 with LibDataBroker-1.1. Source and issues: [github.com/SideQuest-Guild/hitchhiker](https://github.com/SideQuest-Guild/hitchhiker).
