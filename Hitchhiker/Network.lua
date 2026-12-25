-- Hitchhiker/Network.lua
-- What players say about each other, shared on the ride channel: stars and reports after a ride, and admin bans.
--
-- Hitchhiker has no server, so every copy keeps its own picture, built only from what it hears first-hand: the game
-- names the sender of every message, so a vote counts as the sender's own say and can't be passed on by anyone
-- else. One vote per player about another (their newest), counted once however often it's heard.
--
--   * After rating or reporting a ride, your copy sends your vote (V) with the ride's ID and the gold it saw change
--     hands. It sends it again (at most every ANSWER_EVERY) whenever that player asks for a ride on the channel or
--     someone asks about them (K), so copies that weren't online hear it too.
--   * Ride receipts: every copy keeps the ID and partner of every matched ride. A vote about you naming a ride you
--     never had with the voter gets a public denial (Y) from your copy, and every copy drops that vote. That stops
--     ratings from people who never rode with you, as long as your copy is online when the vote goes round, which
--     is when you ask for or take a ride.
--   * Bans (B) come only from admin characters (HH.ADMINS; the game vouches for the sender). A banned player's
--     requests, offers and votes are ignored by every copy, as if each had blocked them. Bans also ship with the
--     addon (Bans.lua) so they reach copies that were never online with an admin.
--
-- What it can't stop: a player with several paid accounts voting for themselves, or an edited copy that lies.
-- Trial accounts can't send addon messages, so free throwaway accounts can't vote.

local _, ns = ...
local HH = ns.HH

local N = {}
ns.Network = N

N.ANSWER_EVERY = 600 -- seconds before your copy repeats its say on the same player
N.ANSWER_DELAY = 4 -- answers wait up to this many seconds, so a crowd of answers doesn't land at once
N.KEEP = 180 * 86400 -- votes older than this are forgotten
N.RECEIPTS = 2000 -- ride receipts kept
N.REPLAY_GAP = 2 -- seconds between ban messages when an admin replays the list

--- Admin characters, by key: their ban messages are trusted. A character's name could pass to someone else if it
-- were deleted, so keep this list to characters you keep.
HH.ADMINS = {
    ["Sir-Escrow"] = true,
    ["Overlord-Escrow"] = true,
    ["Conjured-Divorce"] = true,
    ["Cve-Rce"] = true,
    ["Legs-Behindhead"] = true,
    ["Warren-Buffetts"] = true,
}

HH.SHIPPED_BANS = HH.SHIPPED_BANS or {} -- Bans.lua: key -> server time banned

local ROLE_OF = { rider = "D", driver = "R" } -- your role -> the partner's role, as a vote names it

local function db()
    local net = HH.db.net
    if type(net) ~= "table" then
        net = {}
        HH.db.net = net
    end
    net.votes = net.votes or {} -- [who][voter] = { ride, role, stars, report, paid, at }
    net.denied = net.denied or {} -- [who][voter] = ride ID `who` says they never had with `voter`
    net.bans = net.bans or {} -- [who] = { on, at, by }
    net.mine = net.mine or {} -- [who] = your vote message about them
    net.sent = net.sent or {} -- [who] = when your copy last sent its vote about them
    net.denials = net.denials or {} -- [voter .. ride] = true: denials your copy has sent
    net.receipts = net.receipts or {} -- [ride ID] = { partner, role, paid, ended }
    return net
end
N.DB = db

--- Whether `key` is banned: by the newest of the shipped list and the bans heard from admins.
function N.IsBanned(key)
    if not key or not HH.db then
        return false
    end
    local live, shipped = db().bans[key], HH.SHIPPED_BANS[key]
    if live and (not shipped or live.at >= shipped) then
        return live.on
    end
    return shipped ~= nil
end
HH.IsBanned = N.IsBanned

--- Whether you're on an admin character now (your ban messages count).
function HH.IsAdmin()
    return HH.ADMINS[HH.UnitKey("player") or ""] == true
end

---------------------------------------------------------------------------
-- Receipts and your own votes
---------------------------------------------------------------------------

--- Keep a matched, real ride's receipt: its ID, who it was with, your role and the gold your copy saw.
function N.Receipt(ride)
    if not (ride.id and ride.partner and ride.matched) or ride.test then
        return
    end
    local receipts = db().receipts
    receipts[ride.id] = { partner = ride.partner, role = ride.role, paid = ride.paid or 0, ended = ride.ended }
    local n, oldestID, oldest = 0, nil, math.huge
    for id, r in pairs(receipts) do
        n = n + 1
        if (r.ended or 0) < oldest then
            oldestID, oldest = id, r.ended or 0
        end
    end
    if n > N.RECEIPTS then
        receipts[oldestID] = nil
    end
end

local function reportNumber(ride)
    local list = ride.report and HH.Reasons(ride)
    for i, reason in ipairs(list or {}) do
        if reason == ride.report.reason then
            return i
        end
    end
    return ride.report and #(list or { 1 }) or 0 -- an unknown reason counts as "Something else"
end

local function store(who, voter, m, now)
    local votes = db().votes
    votes[who] = votes[who] or {}
    votes[who][voter] = { ride = m.id, role = m.role, stars = m.stars, report = m.report, paid = m.paid or 0, at = now }
end

--- Your say on ride `ride`'s partner, as stars (ride.stars) and a report (ride.report): what to send. Nothing for
-- a test ride, an unmatched one, or one you've neither rated nor reported.
function N.Share(ride, now, me)
    if ride.test or ride.via or not ride.matched or not ride.partner or not ROLE_OF[ride.role] then
        return {}
    end
    local m = {
        kind = "V", id = ride.id, who = ride.partner, role = ROLE_OF[ride.role], stars = ride.stars or 0,
        report = reportNumber(ride), paid = ride.paid or 0,
    }
    if m.stars == 0 and m.report == 0 then
        return {}
    end
    local net = db()
    net.mine[ride.partner] = m
    net.sent[ride.partner] = now
    store(ride.partner, me, m, now)
    HH.Fire("Network")
    return { { to = "CHANNEL", msg = m } }
end

--- Your vote about `who` again, for listeners who weren't there: when they ask for a ride or someone asks about
-- them. At most every ANSWER_EVERY, after a short random wait. `scope`: who needs it when it can't go to everyone at
-- once (Comm.lua): "duty" for those on duty, or the player who asked.
function N.Answer(who, now, scope)
    local net = db()
    local m = net.mine[who]
    if not m or (net.sent[who] and now - net.sent[who] < N.ANSWER_EVERY) then
        return {}
    end
    net.sent[who] = now
    return { { to = "CHANNEL", msg = m, delay = math.random() * N.ANSWER_DELAY, scope = scope } }
end

--- Ask the channel what everyone thinks of `who`.
function N.Ask(who)
    return { { to = "CHANNEL", msg = { kind = "K", id = "0", who = who } } }
end

---------------------------------------------------------------------------
-- What others say
---------------------------------------------------------------------------

--- A V, Y, K or B message `m` from `sender` on the channel. `me` is your key. Returns what to send.
function N.Heard(sender, m, now, me)
    local net = db()
    if N.IsBanned(sender) and m.kind ~= "B" then
        return {}
    end
    if m.kind == "V" then
        if m.who == sender then
            return {} -- nobody votes on themselves
        end
        store(m.who, sender, m, now)
        HH.Fire("Network")
        if m.who == me then
            local receipt = net.receipts[m.id]
            if not (receipt and receipt.partner == sender) and not net.denials[sender .. m.id] then
                net.denials[sender .. m.id] = true
                net.denied[me] = net.denied[me] or {}
                net.denied[me][sender] = m.id
                return { { to = "CHANNEL", msg = { kind = "Y", id = m.id, who = sender } } }
            end
        end
        return {}
    elseif m.kind == "Y" then
        net.denied[sender] = net.denied[sender] or {}
        net.denied[sender][m.who] = m.id
        HH.Fire("Network")
        return {}
    elseif m.kind == "K" then
        return N.Answer(m.who, now, sender)
    elseif m.kind == "B" then
        if not HH.ADMINS[sender] then
            return {}
        end
        local old = net.bans[m.who]
        if not old or m.at > old.at then
            net.bans[m.who] = { on = m.on, at = m.at, by = sender }
            HH.Fire("Network")
            HH.Fire("Changed")
        end
        return {}
    end
    return {}
end

--- Admins: ban (`on` true) or unban `who`. Sent to every copy on the channel now.
function N.Ban(who, on, now, me)
    if not HH.ADMINS[me] then
        return nil, "Bans only count from an admin character."
    end
    if who == me then
        return nil, "You can't ban yourself."
    end
    db().bans[who] = { on = on and true or false, at = now, by = me }
    HH.Fire("Network")
    HH.Fire("Changed")
    return { { to = "CHANNEL", msg = { kind = "B", id = "0", who = who, on = on, at = now } } }
end

--- Admins, at login: every ban and unban your copy knows, again, one every REPLAY_GAP seconds.
function N.Replay(me)
    if not HH.ADMINS[me] then
        return {}
    end
    local out, i = {}, 0
    for who, b in pairs(db().bans) do
        out[#out + 1] = { to = "CHANNEL", msg = { kind = "B", id = "0", who = who, on = b.on, at = b.at },
            delay = i * N.REPLAY_GAP }
        i = i + 1
    end
    return out
end

---------------------------------------------------------------------------
-- Reading it
---------------------------------------------------------------------------

local function counts(who, vote, voter, net)
    local denied = net.denied[who]
    return not (denied and denied[voter] == vote.ride) and not N.IsBanned(voter)
end

--- What everyone you've heard says about `who`: { stars = average or nil, rated = voters with stars,
-- reports = voters who reported, voters = all counted voters, banned }.
function N.Summary(who)
    local net = db()
    local s = { rated = 0, reports = 0, voters = 0, banned = N.IsBanned(who) }
    local total = 0
    for voter, vote in pairs(net.votes[who] or {}) do
        if counts(who, vote, voter, net) then
            s.voters = s.voters + 1
            if vote.stars > 0 then
                s.rated, total = s.rated + 1, total + vote.stars
            end
            if vote.report > 0 then
                s.reports = s.reports + 1
            end
        end
    end
    s.stars = s.rated > 0 and total / s.rated or nil
    return s
end
HH.PublicRating = N.Summary

--- Every player anyone has said anything about, for the admin tab: { who, summary, votes = { { voter, ride, role,
-- stars, report, reason, paid, at, denied, theirPaid } } }, most reported first. `theirPaid` is what the other
-- side's copy saw for the same ride, when they voted too: compare it with `paid` to check a payment.
function N.Players()
    local net, list = db(), {}
    local seen = {}
    for who in pairs(net.votes) do
        seen[who] = true
    end
    for who in pairs(net.bans) do
        seen[who] = true
    end
    for who in pairs(HH.SHIPPED_BANS) do
        seen[who] = true
    end
    for who in pairs(seen) do
        local entry = { who = who, summary = N.Summary(who), votes = {} }
        for voter, v in pairs(net.votes[who] or {}) do
            local back = net.votes[voter] and net.votes[voter][who]
            local reasons = HH.REPORTS[v.role == "D" and "rider" or "driver"] or {}
            entry.votes[#entry.votes + 1] = {
                voter = voter, ride = v.ride, role = v.role, stars = v.stars, report = v.report,
                reason = v.report > 0 and reasons[v.report] or nil, paid = v.paid, at = v.at,
                denied = not counts(who, v, voter, net),
                theirPaid = back and back.ride == v.ride and back.paid or nil,
            }
        end
        table.sort(entry.votes, function(a, b)
            return a.at > b.at
        end)
        list[#list + 1] = entry
    end
    table.sort(list, function(a, b)
        if a.summary.reports ~= b.summary.reports then
            return a.summary.reports > b.summary.reports
        end
        return a.summary.voters > b.summary.voters
    end)
    return list
end

--- Lua for Bans.lua: every ban in force, so the next release carries them to every copy.
function N.BanListText()
    local lines, keys = { "HH.SHIPPED_BANS = {" }, {}
    local net = db()
    local all = {}
    for who, at in pairs(HH.SHIPPED_BANS) do
        all[who] = at
    end
    for who, b in pairs(net.bans) do
        if b.on then
            all[who] = b.at
        elseif all[who] and b.at >= all[who] then
            all[who] = nil
        end
    end
    for who in pairs(all) do
        keys[#keys + 1] = who
    end
    table.sort(keys)
    for _, who in ipairs(keys) do
        lines[#lines + 1] = ('    ["%s"] = %d,'):format(who, all[who])
    end
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n")
end

--- Forget votes older than N.KEEP.
function N.Prune(now)
    for who, voters in pairs(db().votes) do
        for voter, v in pairs(voters) do
            if now - (v.at or 0) > N.KEEP then
                voters[voter] = nil
            end
        end
        if next(voters) == nil then
            db().votes[who] = nil
        end
    end
end
