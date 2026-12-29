# Hitchhiker

A World of Warcraft: Forever addon for getting anywhere with other players' help. Say where you're going and pick
how: a **ride** from a driver, a **portal** from a Mage, or a **summon** from a Warlock, side by side with what each
costs and how long it takes, and with getting there on your own. Or stay put and have a Mage bring you food and water.
The first player on duty to take it does the rest, and you pay them yourself by trade.

Hitchhiker is peer to peer. It never holds gold and takes no cut: the fare goes straight to the player who got you
there.

![The three ways to Ironforge, in the Rideshare dark look](curseforge/screenshots/trip-dark.png)

![Ordering food and water](curseforge/screenshots/food-dark.png)

![A portal, open and counting down](curseforge/screenshots/portal-dark.png)

## The first time

Opening Hitchhiker for the first time shows how it works: a ride, a portal, a summon and an order played step by step,
what you could sell yourself, and the three looks to pick from. **How it works** on the Settings tab, or `/hh tour`,
shows it again.

## Getting somewhere

1. Open the window (`/hh`, the minimap button, or the addon list on the minimap) on the **Ride** tab.
2. **Where to?** Type a city, a zone, a flight point or a dungeon and pick it from the list (Up, Down and Enter
   work), or press **Map view** and click it on a map (see below). Or `/hh to Booty Bay`. A pin you've put on the game's
   world map is the first thing the box offers.
3. **Choose a ride.** The map shows your way there, and under it is everyone who can take you, cheapest first: what they
   ask, how long they usually take, how many trips they've done, whether they still need helpers, and how many are
   waiting. Under those: asking everyone on Hitchhiker for a ride, a portal or a summon, and **On your own**, the
   fastest way without anyone, by your mount, the flight points you know, boats, zeppelins and the tram. Point at that
   for every step; its button starts an arrow that takes you there, stop by stop (`/hh stop` ends it).
4. **Fare:** when you ask everyone, the box shows the going price, and an empty box pays exactly that. Type another
   amount to offer more or less, down to the minimum (see **Fares**).
5. Press the big button: **Book** for one player, **Request** for everyone. A request goes out for 10 minutes, repeated
   every 45 seconds, so people who come on duty late still see it.

Click the heart on someone you liked: they come first from then on. Click the destination's name on the map to pick
another, or to call a map pin something of your own ("the bank").

Not sure where to go? Before you pick a place, the Ride tab lists everywhere someone can take you this minute, by
continent, then the cities, then the zones from A to Z, with the best price. The four buttons above it narrow it to
**Summons**, **Portals**, **Food** or **Rides**. Point at a row for more, click it to see who goes there.

### The map view

**Map view**, beside the box, shows the same people on a map in Hitchhiker's own window, and **List view** brings the
list back. It starts on your continent, with a marker and the best price at every place someone can take you now. Click a
marker to see your ways there. Click a zone (or turn the mouse wheel) to look closer: there you also see its flight
points and dungeons, and a click on any spot makes that where you're going. Right-click steps back, up to all of Azeroth.
**Summons** and **Portals** narrow the markers, and Hitchhiker remembers which view you like.

### On the maps

The **world map** shows a small gold-rimmed portal at every place someone can take you now, from a single zone to all
of Azeroth: violet for a summon, blue for a Mage's portal, both colours where there's both, with the best price on its
tag. Places too close together share one. Point at a marker for everybody there; click it for a card that books it:
**Request**, **Book on Wuber** or **Whisper**, whichever way that seller takes it, with the others listed under it to
pick instead. Right-click opens the Ride tab. The round Hitchhiker button in the map's top left corner turns the
markers off and on. **Moving route and portal** on the Settings tab also stops them from turning. Just logged in and the
map is empty? "Listening for Wuber..." beside that button means nobody there has been heard yet: they announce
themselves every five minutes or so. With **OpenMap** the markers are on its map.

On a **flight master's map** the same portals glow behind the flight points, and the same card stands beside the map:
"Under a minute. Flying: 4 min." It starts with the one that saves you most, and follows the flight point you point at.
Flying works as always. The Settings tab has a switch for each map. (Wuber draws its own rings there: turn its map
prices off if you'd rather see one set.)

### The arrow

Going on your own, or driving someone, Hitchhiker hands the way to the best arrow you have: **Polestar**'s, then
**TomTom**'s (the one **Questie** steers; Questie has none of its own), then its own small one, which you can drag and
right-click to stop. Polestar routes the whole trip. The others point in a straight line, so they get one stop at a
time: the flight master, then the dock, then where you're going.

A **ride card** then follows the trip, with the buttons for the next step. Its dotted route is live: it fills in as
your driver gets closer, and for a portal or a summon it curls into a ring that fills as the spell comes together,
opens, and counts down the seconds you have (**Moving route** on the Settings tab turns the motion off).

### A ride

Your driver invites you to a group and comes to you: "Your driver arrives in 3 min", with how many yards away they are.
Get on their two-seat mount, or press **Follow your driver**, and press **Pay** when you're there.

### A portal

A Mage invites you and comes to you (or meet them on the way: **Guide me**). Pay them by trade, they open the portal,
and you click it. Paying comes first because the Mage stays behind. A portal is open for a minute, and everyone in the
group can use it.

Going somewhere that isn't a city? If a city's portal gets you most of the way, Hitchhiker offers that one and says how
far is left.

### A summon

A Warlock who's already where you want to go invites you to a group. Stay where you are, press **Step through** when the
summon comes, and pay them there. A summon takes two people besides the Warlock to click it, and the card shows how many
they have.

### Food and water

Click **Food and water** on the Ride tab (or `/hh food`), choose how many stacks of each, and press **Order**. You get
the best your level can use. A Mage conjures it, brings it to where you were when you asked, and trades it for the
fare; the strip under the trade window counts what's in there against what you ordered. Six stacks at most: that's
what a trade holds.

### Waiting your turn

A driver, Mage or Warlock with a rider already can take you as their next. Your card says how many riders are before
you, and it's your turn by itself when they're done. You can leave the line any time.

### Nobody on duty?

Plenty of players sell portals, summons and food without Hitchhiker. It reads Trade, General, Say and Yell for them,
and lists the Warlocks and Mages of **Wuber**, another summoning addon. They show with where they were heard ("in
Trade", "on Wuber"), and what the button does depends on how they can be reached:

- **Book** is for Wuber's Warlocks, and its Mages who deliver food and water. Their addon gets a proper request in a
  hidden message, and their answer, your place in line, how far away your Mage is and the summon itself show on your
  ride card. You type nothing. If they say no, change their price or don't answer, the card says so and your request
  stays up. A Mage bringing your order is told where you are until you have it.
- **Whisper** is for sellers in chat. It opens a message with your request typed in: you press Enter and settle it
  between you, with no ride card. The words are ones that Mage addons which answer by themselves, such as Portal
  Forever and PortalShop, understand too.

After their yes, the card shows how long they say it takes and when you last heard from them, and every step is said in
your chat window too, with a sound when they invite you. If they go quiet for two and a half minutes, or you're not in
their group a minute after the invite, the card says so. **Someone else** then tells them it's off and asks the next one.

Nobody from outside Hitchhiker is rated.

You don't need Wuber, and it makes no difference if you have it. While you're looking, Hitchhiker asks the Warlocks it
knows of whether they're driving. That works whatever layer they're on, and the answers come in within seconds. It knows
the ones it has heard before and the ones they name, so it finds more the longer you play.
[SideQuest Companion](https://sidequest-guild.com/companion), if you run it, adds everyone on the public list of Wuber's
drivers for your realm.

Your request goes to players with Hitchhiker first. If nobody there is on duty for it or takes it, Hitchhiker asks the
sellers on Wuber for you, one at a time and the cheapest first (for food, Mages in your zone before the rest of the
continent). It goes up to **Book their sellers for me, up to** on the Settings tab, 5g unless you change it. If you type
a fare yourself, that's the limit instead. Nothing is paid until you trade the gold. Someone who wants more is never
booked without you: you hear a sound, and the card's big button shows their price.

A Mage or Warlock advertising with a `[Wuber]` or `[Wuber Eats]` line in chat is asked the same silent way. Anyone else in
chat needs a real whisper, which the game wants you to send: it's typed for you, and you press Enter.

### Ranks, trips and stars

Every seller shows what's known of them, in the lists, on the maps, in the tooltips and on the ride card:

- **From their own addon:** a Wuber Warlock's title and the summons they've done, a Wuber Eats Mage's title and at least
  how many deliveries it takes. Another addon that plugs in can give a rank, trips and stars too.
- **On Hitchhiker:** a rank for the trips they've driven (Newcomer, Thumb Up, Backpacker at 5, Navigator at 25,
  Trailblazer at 100, Road Captain at 250, Legend of the Road at 1000), and the public stars from everyone who rode with
  them. Your own rank and the trips to the next one are on the History tab.
- **From you:** how many rides you've had with them.

Trips are counted by each player's own copy, so take them as their word. The stars come from other players.

On the Settings tab, **Show people from outside Hitchhiker** turns all of this off, and each service has its own switch.

While your own request is out, **Ask in chat too** puts it in your chat box on Trade, for you to send. Mages and
Warlocks with any other addon, or none, see it there.

### Paying

**Pay** opens a trade. A strip under the trade window says what to type in which box, with a 10% and a 20% tip worked
out, and counts what's in as you type. For a summon or a portal it also says what the flight costs. It warns you if you're short, if you typed far too much, or if the trade is with somebody else.
The game lets no addon put gold in a trade, so you type it, and you both press the game's Trade button. Every trade with
your driver during the trip counts toward the fare.

## On duty

1. On the **Drive** tab, turn on **On duty**, and choose what you offer and from how much: **rides** for everyone,
   **portals** and **food** if you're a Mage who can make them, **summons** if you're a Warlock with the ritual.
2. Each new request you could take pops up with the fare, the rider, the pickup and the destination, and 30 seconds to
   **Accept** (or decline), with a sound and a taskbar flash (you can turn those off). **Map** shows the route on the
   world map. You only see portals to cities you know, and summons to within 500 yards of where you stand.
3. The list on the Drive tab shows every open request; **Take it** works there too. Hover a row for the details; click
   it to see it on the map.
4. With a rider already, accept up to three more: they wait in your line, know how many are before them, and the next
   one starts by itself when you're done. The card shows who's next, and **Let go** if you can't make it.

The card always has one big button, and it says what it does: **Invite**, **I'm here**, **Cast Portal: Ironforge**,
**Conjure Water (20 of 40)**, **Dropped off**, **Finish**.

People asking in chat for something you sell are listed too (**People asking in chat too** turns that off): **Whisper**
opens a message to them with your offer in it. **Advertise in chat** puts a line with what you sell and your prices in
your chat box on Trade. Hitchhiker never sends a chat line or a whisper by itself: you press Enter.

While you're on duty, other players' Hitchhiker sees what you offer, your prices and where you are, so they can tell how
long you'd take. Turn it off and you're off the list.

When you accept, the rider's addon picks the first who answered. If someone beat you to it, Hitchhiker says so.

**As a Mage:** the arrow leads you to the rider. Once they're in your group, the card has the cast button for their
portal, which also says when you're out of runes or the spell is on cooldown. If they miss it, cast again.

**As a Warlock:** stay where you are with two helpers. Invite the rider, and the card's cast button targets them and
starts the ritual. Both cards move along by themselves as you cast and as the rider lands.

**With an order for food and water:** the big button conjures what's missing, at the rank the rider's level can use.
 When you've got it all, go to them, open the trade and right-click the stacks in your bags. The trade that pays for
 it ends the delivery.

**With Wuber installed too:** turn on **Take Wuber's riders** on the Settings tab, and while you're on duty for
 summons Wuber shows you to its riders as one of its drivers and hands their requests to Hitchhiker. Wuber's own
 driver mode rests meanwhile.

**As a driver:** an arrow and a line on the world map lead you to the pickup, then to the destination once the rider is
aboard (**Arrow and map line** on the Settings tab turns them off):

- **Invite** puts the rider in your group, **Guide me** puts the arrow back on the pickup, and **I'm here**
  tells the rider you've arrived.
- **Rider aboard** once they're on your mount or following you.
- **Dropped off** when you're there. The ride finishes by itself once the rider has paid the fare by trade, or
  press **Finish**.

## Fares

A **portal** or a **summon** pays at least **30 silver**: a Mage's Rune of Portals costs 20 of it, and a summon takes
three people. **Food and water** pays at least **5 silver a stack**. What people really ask is up to them, and
Hitchhiker shows the cheapest price on duty.

A **ride** has a minimum fare of **10 silver, plus 1 silver per 200 yards** in a straight line from pickup to
destination, rounded up to the silver. A trip to another continent is 10 silver plus a flat **50 silver**. Every
copy of Hitchhiker works the minimum out the same way from the request's two places, so a request asking less
never reaches a driver. Riders can always offer more.

| Ride | Distance | Minimum |
|---|---|---|
| Stormwind to Goldshire | 780 yd | 14s |
| Stormwind to Sentinel Hill | 1,870 yd | 20s |
| Stormwind to Darkshire | 2,420 yd | 23s |
| Stormwind to Ironforge | 4,340 yd | 32s |
| Stormwind to Darnassus | another continent | 60s |

## Travel times

Times are the quickest of three guesses, from wherever the one asking stands:

- **Hitchhiker's own route planner:** every flight path, boat, zeppelin and the Deeprun Tram, from the game's own
  files. It only uses flight points you've been to. Waiting for a ship counts as half its round trip or so, since
  nobody can see where it is. A driver carrying you takes ships, never flight paths.
- **Straight there at your best speed:** flying where you can fly, else your mount, else running, with Aspect of
  the Cheetah, Travel Form or Ghost Wolf if you know them. Hitchhiker learns your real speeds as you play.
- **[Polestar](https://github.com/fitzforge/polestar)'s route planner,** when you have Polestar installed: it
  counts your Hearthstone too. With Polestar, the arrow and map line are Polestar's own, routed the way it would walk
  you there.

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

The **History** tab lists your last 200 trips, with **Rate**, **Report**, **Copy log** and **Block**/**Unblock**. Once
you've driven, it starts with what that earns you: today, the last 7 days, an hour on duty, and which hours of the day
pay best.

## Looks

On the **Settings** tab, or in the tour, click how Hitchhiker should look. Everything changes right away, with your place,
your ride and what you typed as they were. In a fight it waits until the fight is over.

- **Classic:** the game's own frames and fonts.
- **Rideshare:** like a rideshare app: white sheets, black type and buttons, a blue Accept on ride requests.
- **Rideshare dark:** the same in dark mode.

The Settings tab also hides or shows the minimap button. Left-click it for the window, right-click for Settings.

## Commands

- `/hh` or `/hitchhiker`: the window
- `/hh to Booty Bay`: the ways to get there
- `/hh food`: order food and water
- `/hh tour`: how it works, and the looks
- `/hh drive`: on or off duty
- `/hh stop`: stop the arrow that takes you somewhere on your own
- `/hh cancel`: call off your ride
- `/hh unblock First Surname`: unblock a player

## How it works

- Requests go out as hidden addon messages on a custom chat channel, `HitchhikerRides`, which Hitchhiker joins a
  few seconds after you log in and takes out of your chat windows. If that channel is locked, every copy moves to
  `HitchhikerRides2`, then `HitchhikerRides3`. It always takes the last channel number, so General stays `/1` and
  Trade `/2`, and it's a temporary channel: the game doesn't rejoin it on its own next time you log in.
- Some realms refuse addon messages in chat channels. The game sends a delivered message back to whoever sent it, so
  Hitchhiker notices when that stops, and whispers instead: to the players in its channel, those on duty first, and to
  your guild. It tries the channel again every 10 minutes.
- Forever splits each server into layers, and a channel may not reach all of them. So when you look for someone,
  Hitchhiker also whispers up to six Hitchhiker players it met before and hasn't heard on the channel. They answer for
  themselves and name others on duty; each of those is asked too, and only listed on their own answer, so nobody can put
  someone else on duty. Your request then goes to them by whisper as well.
- To find Wuber's Warlocks on every layer, it sends the ones it knows of the hidden question their addon asks: four every
  five seconds at most, for a minute and a half after you look, and nobody twice in five minutes. Names other players
  pass on only count from someone it just asked, and a Warlock is listed on their own answer alone.
- To hear the rest of Wuber's people, it joins the channels they announce themselves on (`WuberRideA`, `WuberLiftA`
  and so on, ending in `H` for the Horde), hidden like its own: two at once until one of them speaks, then that one. It
  starts when you log in and leaves 15 minutes after you last looked for someone. It only listens and never sends
  anything there. The **Wuber** switch on the Settings tab turns it off.
- Those it can only hear announce themselves about every five minutes, so the list grows over the first few minutes after
  you log in. It's kept over a `/reload`.
- The game allows 20 chat channels. If you're in 18 already, there's no room to listen to other services, and the Ride
  tab says so.
- Another addon can list its own service: `HitchhikerAPI.AddSource` (described in `Hitchhiker/Elsewhere.lua`) takes a
  channel, a message prefix and a function that reads its announcements. It gets its own switch on the Settings tab.
- Everything between a rider and their driver goes by hidden addon whispers.
- Rider and driver need versions of Hitchhiker that speak the same message format. When the format changes (as
  it did when portals and summons were added), older copies stop seeing newer requests until they update.
- A player who sends more than 8 messages in 10 seconds is ignored for the rest of that window.
- Place names from other players are cleaned before they're shown, so nobody can slip links or textures into
  your window.

## What no addon can do

- **Follow on its own.** The game only follows on a click or key press, so you press Follow. The button can't
  change during a fight; it catches up after.
- **Put gold in a trade, or accept one.** You type the amount, and you each press the game's Trade button.
- **Cast a portal or a summon.** The Mage or Warlock presses the card's button, and their helpers click the portal.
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
luajit tests/preview/record.lua   # builds every screen; tests/preview/README.md turns them into pictures
luacheck Hitchhiker tests
uv run tools/textures.py          # redraws the icons and the portal
uv run tools/routes.py            # flights, boats and zeppelins again, after a game update (set BUILD in it)
```
