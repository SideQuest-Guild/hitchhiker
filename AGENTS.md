# Hitchhiker

A World of Warcraft: Forever addon (Lua) for peer-to-peer rides: riders ask on a hidden channel, drivers get a
popup, the first offer wins, the rider pays the driver by trade. `README.md` explains it to players in plain
words; keep it current.

`curseforge/` is the CurseForge page, written for that page (features first) rather than cut from the README:
`summary.txt` (the one-line summary), `description.md`, and the logo, `icon.svg` with `icon-512.png`,
`icon-400.png` and `icon-64.png`. When the README changes something a player would notice, change
`description.md` too. Render the PNGs with WebKit (`qlmanage -t -s 1024 icon.svg`, then scale with `magick`):
ImageMagick's own SVG renderer drops gradients and dashed strokes.

## Layout
- `Hitchhiker/`: the addon. `Hitchhiker.toc` lists the files in load order.
  - `Core.lua` helpers and saved data, `Protocol.lua` the wire format, `Rides.lua` the ride state machine (and
    the fare floor, `R.MinFare`), `Location.lua` your place, map pin and the game's waypoint, `Travel.lua` yards,
    speeds, travel times and the ride's goal, `Bans.lua` the shipped ban list, `Network.lua` shared ratings, ride
    receipts and admin bans, `Ledger.lua` history, your ratings, reports, blocklist, `Comm.lua` the channel,
    whispers and the actions the UI calls, `Sample.lua` developer mode's made-up riders, history and ratings,
    `Trade.lua` paying by trade. None of these draw frames.
  - `UI/`: `Theme.lua` the looks (Classic, Rideshare, Rideshare dark), `Widgets.lua` every builder in the theme in
    use, `Popup.lua` the driver's request card, `Card.lua` the ride cards (with the secure Follow button),
    `Nav.lua` the driver's arrow and the world-map overlay, `Rate.lua` rating/report/log, `Window.lua` the tabs
    and slash commands, `Minimap.lua` the LibDBIcon button.
  - `Media/`: `icon.tga`/`icon-square.tga` (the route tile), shapes for the flat themes (`circle`, `ring`,
    `square`, `star`, `shadow`), and Inter (OFL). `Libs/`: LibStub, CallbackHandler, LibDataBroker, LibDBIcon.
- `tests/run_tests.lua` runs everything but `UI/` outside the game against a fake client.

## Themes
- Frames are built once, in the theme picked at load; changing it takes a reload (Settings tab).
- Build UI only through `Widgets.lua` (`W.Button`, `W.Label` roles, `W.Surface`, ...), so every theme gets it.
  Colours in text go through `W.Color(role, text)`, never fixed codes: gold on white is unreadable.
- `SetScript` on a widget drops the hooks `Widgets.lua` put on it (placeholders, hover); use `HookScript`.
- Names: the flat looks copy a rideshare app's look, not its name or logo. Keep "Uber" out of the addon and
  its pages.

## Developer mode
- On for Battle.net accounts in `HH.DEVELOPERS` (a djb2 hash of the lower-cased BattleTag, `HH.Hash`), switchable
  on the Debug tab. It adds the Debug tab (message log, channel, both seats, "Ask a test ride"), shows every
  request unfiltered, and makes `HH.test`, a second seat: your own requests reach it and it can take them.
- The test seat's messages never leave the client (`Comm.lua` `send`/`loop`), and a test ride pays without a
  trade and doesn't count in anyone's stats. Keep it that way: developer mode must never change what other copies
  receive.
- Sample data (`Sample.lua`, Debug tab "Fill with sample data") is the same rule for made-up players: its riders
  are seats in `HH.samples` played by this client like the test seat (they accept, ride and pay at drop-off), and
  its history, people, blocks and votes are written straight to the saved data. Sample rides are test rides
  marked `sample`, so they're never shared, answered for, asked about or banned; Clear removes every trace by
  name. A test checks no sample name ever reaches `SendAddonMessage`.

## Working
- Before you commit: `luajit tests/run_tests.lua` and `luacheck Hitchhiker tests`. CI runs the same.
- Commits are SSH-signed through the SSH agent (Secretive). If signing fails, ask the user to approve or unlock
  it; never turn signing off.
- Commit subjects are Conventional Commits written as plain sentences; they become the CurseForge changelog.
- Releases: as in `../quest-ping`: `git cliff --tag vX.Y.Z -o CHANGELOG.md`, commit "docs: changelog for vX.Y.Z",
  signed annotated tag "Hitchhiker vX.Y.Z", push `main` and the tag. The release workflow uploads to CurseForge
  (project 1817318, `X-Curse-Project-ID` in the `.toc`) with the repo's `CF_API_KEY` secret, then publishes the
  GitHub release.
- `AGENTS.md` is in the global gitignore; add it with `git add -f AGENTS.md`.

## Rules that bite
- **No gold through anyone but rider and driver.** Blizzard bans "organizations who offer boosting, matchmaking,
  escrow, or other non-traditional services, including those offered for gold" (support article 187406,
  reaffirmed January 2026), and its add-on policy bans charging for "services related to the add-on", in-game ads
  and in-game donation requests. So: no house cut, no fees, no held gold, no paid features, and no tip-the-author
  prompt in the game. The author tip (Sir Escrow / Overlord Escrow) lives only in the README and CurseForge page.
- The wire format (`Protocol.lua`) is a contract between every installed copy. Change it only with a new
  `P.VERSION`; old copies ignore messages of another version.
- Text from other players goes through `HH.Clean` before it's shown or stored: it strips `|` (colour, texture and
  link escapes) and `~` (the field separator).
- The Follow button is secure: change its attributes, position or visibility only out of combat. Never anchor it
  (or any secure frame) to another frame: the frame it hangs off becomes protected, and showing, hiding or
  resizing that frame in a fight is then blocked (ADDON_ACTION_BLOCKED on `HitchhikerCard:SetShown()`, seen in
  game). It sits on UIParent at the card's screen position instead.
- Shared ratings (`Network.lua`): a copy only ever takes a vote as the sender's own say (the game vouches for
  the sender) and never passes someone else's on, since that can't be checked. Keep it that way. A vote about you
  naming a ride your receipts don't have gets a public denial (Y); only the player voted on may deny. Bans count
  only from `HH.ADMINS` characters and from `Bans.lua`. Notes and your blocklist never leave the client.
- The admin list is character names, because other copies can't see anyone's Battle.net account. A deleted
  character's name can be taken by someone else, so keep `HH.ADMINS` to characters that stay.
- The fare floor (`R.MinFare`, from `HH.MinFare`) must come out the same on every copy: it uses only the
  request's two places. Copies with different numbers disagree about which requests to hide, so change them only
  with a new `P.VERSION`, like the wire format.
- Polestar is GPL-3.0; Hitchhiker is MIT. Use Polestar only at runtime through `Polestar.Nav.API` (version 1:
  `Estimate`, `Navigate`, `Cancel`, `Active`; Polestar's `Nav/Journey.lua`), with Polestar as an optional
  dependency. Never copy its code or data, and never reach into the rest of the `Polestar` table: only `Nav.API`
  is a contract. Its planner times walks at running speed, which is why `HH.Estimate` also tries the straight
  line at your own speed and takes the quicker.

## The Forever client
See `../addon/AGENTS.md` ("The Forever client") for where to check an API and the facts that bite. For this
addon (checked 2026-11-16 against `Ketho/BlizzardInterfaceResources` and `Gethe/wow-ui-source`, branch
`forever`):
- No realms. A character is "First Surname"; whispers, invites and trades take "First-Surname". `HH.Key` folds
  every shape into that form.
- `JoinTemporaryChannel`, `LeaveChannelByName`, `GetChannelList`, `C_ChatInfo.SwapChatChannelsByChannelIndex`
  (no restrictions), `GetChannelName`, `C_ChatInfo.SendAddonMessage` (results in
  `Enum.SendAddonMessageResult`), `C_PartyInfo.InviteUnit`, `InitiateTrade`, `C_TradeInfo.SetTradeMoney`
  (`HasRestrictions`: call it from a click), `GetPlayerTradeMoney`, `GetTargetTradeMoney`,
  `C_Map.GetUserWaypoint`, `C_Map.SetUserWaypoint`, `C_SuperTrack.SetSuperTrackedUserWaypoint`, `FollowUnit`
  (hardware event only; Hitchhiker uses a secure `/follow partyN` button) all exist.
- `C_Map.GetPlayerMapPosition` and `GetBestMapForUnit` work for the player and party members only.
- Trial accounts can't send addon messages.

## Not yet checked in game
- Whether addon messages on a custom channel reach the other faction (the "other faction" filter assumes they
  may).
- Whether `/follow party1` and two-seat mounts behave as expected on Forever.
- That `ChatFrame:RemoveChannel` keeps the ride channel out of every chat window after a reload.
- That `JoinTemporaryChannel` isn't rejoined at the next login, and that swapping keeps General `/1` (an earlier
  build's permanent join put the ride channel at `/1`, seen in game on 2026-11-18).
- The speed spell IDs in `Travel.lua` (5118, 13159, 783, 2645) on Forever; learned speeds cover them if wrong.
- What `GetUnitSpeed`'s flight speed reports while skyriding, and whether `IsFlyableArea` is true where Forever
  lets you fly.
