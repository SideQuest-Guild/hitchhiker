# Changelog

## v0.4.0 (2026-12-29)

### New

- A short tour the first time you open Hitchhiker, and all three looks change right away without a reload
- Map view on the Ride tab: see who can take you where on a map, and click it to say where you're going

### Fixed

- An empty world map says when it's still listening for Wuber's Warlocks, instead of showing nothing
- Markers, prices and routes show on the world map with OpenMap installed, which used to cover them

## v0.3.0 (2026-12-25)

### New

- Find and book portals, summons, food and rides in one place, from Hitchhiker, Wuber and public chat, on the Ride tab, the world map and the flight map
- Request or order once and the sellers are asked for you, up to your limit, with everyone's rank, trips and stars on show

### Fixed

- A seller who let your last request pass without a word is asked last, and the card counts down how long they have to answer

## v0.2.0 (2026-11-27)

### New

- Public ratings like a rideshare app: every driver and rider shows stars and reports from everyone's rides with them, ratings for rides that never happened are denied and dropped, both sides' record of the payment can be compared, and admins can ban scammers for every copy
- Developer mode's Fill with sample data: made-up riders asking near you that you can drive end to end, a ride history and public ratings, all kept on your own client

### Fixed

- The Admin tab's Copy ban list button stays inside the window in the Classic look

## v0.1.0 (2026-11-19)

### New

- Ask for a ride or drive one: riders ask on a hidden channel, drivers get a popup, the first to accept picks the rider up, and the rider pays the driver by trade with an optional tip; rate, report or block after every ride
- Rideshare and Rideshare dark looks next to Classic, a minimap button and icon, a ride request card with a 30-second countdown, and Follow your driver only while your driver is in your group
- Drivers see how far away and how long until each pickup, riders see when their driver arrives, every trip has a minimum fare set by its distance, and drivers get an arrow and a map line to the pickup and then the destination

### Fixed

- Use map pin works on Forever, whose map pin position is a plain x and y with no GetXY
- The ride card no longer trips a blocked-action error in combat, which the Follow button anchored to it caused
- Fares cost far less: at least 10 silver plus 1 silver per 200 yards (Stormwind to Sentinel Hill is 20 silver), and 60 silver to another continent
- Hitchhiker's hidden ride channel no longer takes channel 1 from General: it joins as a temporary channel and keeps the last number

