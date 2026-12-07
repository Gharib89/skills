# Routing: the routes table, pace and the ask

`scripts/` is under this skill's base directory. `route.sh` reads the fleet
file's routes table: each job kind maps to an ordered list of driver, exact
model id and effort, the `code` row keyed by Size. Setup writes the defaults;
edit the table, never the script, after a model release.

## How a pick is made

- An entry's candidates are the instances of its driver; floors, the weekly
  reserve, a failed auth and `route: false` skip one, and two instances of one
  driver go to the one with more weekly headroom.
- An instance the quota read lists but a non-empty fleet-file `providers`
  lacks is skipped, and refused when named with `--instance`, so a stale quota
  read cannot launch on a provider the owner removed.
- **`route: false`** on a provider's fleet-file entry keeps that instance out
  of route's own picks, for every job kind, `--model` and `--raise`, with or
  without `--owner-go`, and out of a second view's automatic readers, the Grok
  stand-in included. Only `--instance`, or a second view's `--third`, naming
  that instance launches on it.
- **Pace** is read on the bucket the entry's model draws from. An instance is
  behind pace when its weekly remaining is below the share of the week still
  to run, ahead of pace otherwise; a bucket with no readable reset is on pace.
- The first entry wins unless it is behind pace while a later entry is ahead.
  A pick from a later entry is a fallback: route's `fallback` says why, and the
  launch records it on the entry as `route_reason`. Never ask about one.
- `text` ignores the order: the candidate furthest ahead of pace wins.
- An instance with no quota read (Grok, Cursor, Antigravity) is never picked
  on its own; it launches only when the owner names it (`--instance`).

## When the owner is asked

Only in two cases, each a need with your recommendation first:

1. `no_instance`: no candidate can launch, an instance the owner named
   included. Reason `no-instance`, its why route's `reason`.
2. `ask`: a raise (code only) would land on a behind-pace instance and no
   ahead-of-pace one offers that rung. Reason `route-ask`, its options
   `wanted` (on `wanted_instance_id`) and `tier`, its why naming `bucket` and
   `reason`; then rerun the launch with `--wanted yes` or `--wanted no`. When
   either rung has no candidate at all, nothing is asked: the other launches.

A missing routes table, or one whose schema route does not read, exits 2 by
name: run setup, which writes the defaults.

When an instance's weekly bucket resets within the hour, route drops its
weekly reserve to 0, so queued work spends what the week has left; its 5 hour
floor still holds, and a weekly bucket at 0 still skips it. The floors are per
instance (a provider entry's own `five_hour_floor` and `weekly_reserve`, else
the file's), and the 5 hour floor holds on every driver with a 5 hour bucket.

`scripts/review-check.sh <pr>` is the Codex quota check the ship profile's
`Quota-check:` names. It reads the same quota file and the same per-instance
floors as route; its steps, thresholds and log are in its header.
