# Hitchhiker

A World of Warcraft: Forever addon (Lua) for peer-to-peer rides: riders ask on a hidden channel, drivers get a
popup, the first offer wins, the rider pays the driver by trade. `README.md` explains it to players in plain
words; keep it current. `curseforge/description.md` is the README without Install and Develop.

## Layout
- `Hitchhiker/`: the addon. `Hitchhiker.toc` lists the files in load order.
  - `Core.lua` helpers and saved data, `Protocol.lua` the wire format, `Rides.lua` the ride state machine,
    `Location.lua` places and waypoints, `Ledger.lua` history, ratings, reports, blocklist, `Comm.lua` the channel,
    whispers and the actions the UI calls, `Trade.lua` paying by trade. None of these draw frames.
  - `UI/`: `Widgets.lua` builders, `Popup.lua` the driver's popup, `Card.lua` the ride card (with the secure Follow
    button), `Rate.lua` rating/report/log, `Window.lua` the tabs and slash commands.
- `tests/run_tests.lua` runs everything but `UI/` outside the game against a fake client.

## Working
- Before you commit: `luajit tests/run_tests.lua` and `luacheck Hitchhiker tests`. CI runs the same.
- Commits are SSH-signed via 1Password. If signing fails, ask the user to unlock it; never turn signing off.
- Commit subjects are Conventional Commits written as plain sentences; they become the CurseForge changelog.
- Releases: as in `../quest-ping` (`git cliff --tag vX.Y.Z -o CHANGELOG.md`, signed tag, push). The release
  workflow uploads to CurseForge once the `.toc` has an `X-Curse-Project-ID` and the repo has a `CF_API_KEY`.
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
- The Follow button is secure: change its attributes, position or visibility only out of combat.
- Ratings and reports stay local on purpose. Shared reputation would be forgeable by anyone who joins the channel.

## The Forever client
See `../addon/AGENTS.md` ("The Forever client") for where to check an API and the facts that bite. For this
addon (checked 2026-11-16 against `Ketho/BlizzardInterfaceResources` and `Gethe/wow-ui-source`, branch
`forever`):
- No realms. A character is "First Surname"; whispers, invites and trades take "First-Surname". `HH.Key` folds
  every shape into that form.
- `JoinChannelByName`, `GetChannelName`, `C_ChatInfo.SendAddonMessage` (results in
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
