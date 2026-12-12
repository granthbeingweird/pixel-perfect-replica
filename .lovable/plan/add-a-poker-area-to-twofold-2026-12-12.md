# Add a poker area to Twofold

## What will change
- Add a separate Poker destination with a lobby, room setup, private invitations, and playable Texas Hold’em tables; keep the puzzle pages and flows intact.
- Support 2–9 seats, virtual starting stacks and blinds, dealer rotation, private/public rooms, sitting out, and rejoining.
- Implement pre-flop, flop, turn, and river with check, call, bet, raise, fold, and all-in. Resolve best hands and split pots at showdown.
- Show a player's hole cards only to that player. Keep room chat, table activity, turn timing, and results available during play.

## Technical approach
- Use authenticated server functions to verify the acting player and call database procedures that validate and apply each game transition atomically.
- Keep hidden deck and hole-card data separate from the public table state; use row-level access rules so players can only read their own cards. Broadcast only safe public changes.
- Use a worker-compatible poker hand evaluator on the server for showdown; never accept client-submitted cards, winners, or chip totals.
- Reuse the site's guest identity and real-time services. Keep all chips virtual, with no deposits, cash prizes, or cash value.

## Implementation stages
1. Add isolated poker room, seat, hand, card, action, and chat storage with access rules and server-only game procedures.
2. Add authenticated server operations for room setup/joining, dealing, betting, timeouts, results, and rematches; add hand-evaluation tests.
3. Build the lobby, room creation, invitation/join flow, and real-time poker table using the existing visual foundation.
4. Verify privacy, betting/rules, simultaneous actions, reconnect behavior, mobile layout, and the unchanged puzzle pages.

## Boundaries
- Preserve the existing jigsaw area and its database tables.
- No real-money gambling, deposits, withdrawals, cash prizes, payments, or redeemable chips.
- Turn expiration will be enforced when the table advances; a continuously running external scheduler is not assumed.
