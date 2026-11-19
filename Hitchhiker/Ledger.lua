-- Hitchhiker/Ledger.lua
-- What you keep after a ride: the history, your star ratings of the people you rode with, the problems you
-- reported and your blocklist. Your stars and reports are also shared with every copy (Network.lua), where they
-- make up each player's public rating; your blocklist and your notes stay yours.
--
-- Hitchhiker holds no gold, so it can't refund anyone. A report records what went wrong, blocks the player (their
-- requests and offers stop reaching you) and gives you the ride's log to paste into a ticket or a message.

local _, ns = ...
local HH = ns.HH

HH.REPORTS = {
    rider = { "Driver never came", "Driver left me partway", "Driver asked for more gold", "Rude or harassing",
        "Something else" },
    driver = { "Rider didn't show", "Rider didn't pay", "Rider paid less than the fare", "Rude or harassing",
        "Something else" },
}

local function person(key)
    local people = HH.db.people
    people[key] = people[key] or { rides = 0, stars = 0, rated = 0, reports = 0 }
    return people[key]
end

--- Keep a finished or cancelled ride in the history (newest last, at most HH.HISTORY).
function HH.Record(ride)
    local history = HH.db.history
    ride.record = true
    history[#history + 1] = ride
    while #history > HH.HISTORY do
        table.remove(history, 1)
    end
    if ride.partner and ride.state == "done" and not ride.test then
        local p = person(ride.partner)
        p.rides = p.rides + 1
        p.last = ride.ended
    end
    ns.Network.Receipt(ride) -- so your copy can tell a real vote about you from a made-up one
end

--- Rate the ride 1 to 5 stars; rating it again replaces your earlier stars.
function HH.Rate(ride, stars)
    if not ride.partner or stars < 1 or stars > 5 then
        return
    end
    local p = person(ride.partner)
    if ride.stars then
        p.stars, p.rated = p.stars - ride.stars, p.rated - 1
    end
    ride.stars = stars
    p.stars, p.rated = p.stars + stars, p.rated + 1
    HH.ShareVote(ride)
    HH.Fire("Changed")
end

--- Record a problem with the ride and block the other player.
function HH.Report(ride, reason, note)
    if not ride.partner then
        return
    end
    ride.report = { reason = reason, note = HH.Clean(note, 200), at = GetServerTime() }
    local p = person(ride.partner)
    p.reports = p.reports + 1
    HH.ShareVote(ride)
    HH.Block(ride.partner, reason)
end

function HH.Block(key, reason)
    HH.db.blocked[key] = { at = GetServerTime(), reason = reason }
    HH.Fire("Changed")
end

function HH.Unblock(key)
    HH.db.blocked[key] = nil
    HH.Fire("Changed")
end

function HH.IsBlocked(key)
    return HH.db.blocked[key] ~= nil
end

--- What's known of `key`: the public rating from everyone who rode with them ("4.8 stars from 23, 1 report"),
-- then your own rides with them ("you: 3 rides, 5.0"). "Banned" first when an admin banned them. Nil for a stranger.
function HH.Reputation(key)
    local parts = {}
    local s = HH.PublicRating(key)
    if s.banned then
        parts[#parts + 1] = "BANNED"
    end
    if s.stars then
        parts[#parts + 1] = ("%.1f stars from %d"):format(s.stars, s.rated)
    end
    if s.reports > 0 then
        parts[#parts + 1] = s.reports == 1 and "1 report" or (s.reports .. " reports")
    end
    local p = HH.db.people[key]
    if p and (p.rides > 0 or p.rated > 0) then
        local mine = p.rides == 1 and "you: 1 ride" or ("you: " .. p.rides .. " rides")
        if p.rated > 0 then
            mine = mine .. (", %.1f"):format(p.stars / p.rated)
        end
        parts[#parts + 1] = mine
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

local STATE_TEXT = {
    requested = "Requested", offered = "Offered to drive", assigned = "Matched", arrived = "Driver at pickup",
    riding = "Rider aboard", dropped = "Dropped off", paid = "Paid", done = "Done", cancelled = "Cancelled",
    lost = "Another driver took it", ["driver busy"] = "Driver dropped out",
}
HH.STATE_TEXT = STATE_TEXT

--- The ride as plain text, for a ticket or a message: who, where, what was paid and every step with its time.
function HH.LogText(ride)
    local lines = {
        ("Hitchhiker ride %s"):format(ride.id or "?"),
        ("You were the %s. %s: %s"):format(ride.role or "?", ride.role == "rider" and "Driver" or "Rider",
            ride.partner and HH.Display(ride.partner) or "none"),
        ("From: %s"):format(ride.from and ride.from.text or "?"),
        ("To: %s"):format(ride.to and ride.to.text or "?"),
        ("Fare: %s. Paid by trade: %s."):format(HH.Money(ride.fare), HH.Money(ride.paid)),
    }
    for _, entry in ipairs(ride.log or {}) do
        lines[#lines + 1] = ("%s  %s%s"):format(date("%Y-%m-%d %H:%M:%S", entry.t), STATE_TEXT[entry.e] or entry.e,
            entry.note and (" (" .. HH.Display(entry.note) .. ")") or "")
    end
    if ride.report then
        lines[#lines + 1] = ("Reported: %s%s"):format(ride.report.reason,
            ride.report.note ~= "" and (". " .. ride.report.note) or "")
    end
    return table.concat(lines, "\n")
end
