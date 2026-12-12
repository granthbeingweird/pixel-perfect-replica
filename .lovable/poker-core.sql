create table public.poker_rooms (
  id uuid primary key default gen_random_uuid(),
  creator_id uuid not null,
  name text not null check (char_length(name) between 2 and 48),
  is_private boolean not null default true,
  max_players smallint not null check (max_players between 2 and 9),
  starting_chips bigint not null check (starting_chips between 100 and 1000000),
  small_blind bigint not null check (small_blind > 0),
  big_blind bigint not null check (big_blind > small_blind),
  status text not null default 'waiting' check (status in ('waiting', 'playing', 'closed')),
  player_count smallint not null default 0,
  hand_number integer not null default 0,
  dealer_seat smallint,
  current_hand_id uuid,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '7 days'
);
grant select on public.poker_rooms to authenticated;
grant all on public.poker_rooms to service_role;
alter table public.poker_rooms enable row level security;

create table public.poker_seats (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  user_id uuid not null,
  seat_no smallint not null,
  nickname text not null check (char_length(nickname) between 1 and 24),
  chips bigint not null check (chips >= 0),
  is_sitting_out boolean not null default false,
  last_seen timestamptz not null default now(),
  left_at timestamptz,
  unique (room_id, user_id)
);
grant select on public.poker_seats to authenticated;
grant all on public.poker_seats to service_role;
alter table public.poker_seats enable row level security;

create table public.poker_invites (
  room_id uuid primary key references public.poker_rooms(id) on delete cascade,
  token_hash text not null
);
grant all on public.poker_invites to service_role;
alter table public.poker_invites enable row level security;

create table public.poker_hands (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  hand_number integer not null,
  status text not null check (status in ('preflop', 'flop', 'turn', 'river', 'showdown', 'complete')),
  board text[] not null default '{}',
  pot bigint not null default 0,
  current_bet bigint not null default 0,
  min_raise bigint not null,
  dealer_seat smallint not null,
  small_blind bigint not null,
  big_blind bigint not null,
  turn_user_id uuid,
  action_deadline timestamptz,
  public_result jsonb,
  started_at timestamptz not null default now(),
  settled_at timestamptz,
  unique (room_id, hand_number),
  check (cardinality(board) <= 5)
);
grant select on public.poker_hands to authenticated;
grant all on public.poker_hands to service_role;
alter table public.poker_hands enable row level security;

create table public.poker_hand_players (
  hand_id uuid not null references public.poker_hands(id) on delete cascade,
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  user_id uuid not null,
  seat_no smallint not null,
  nickname text not null,
  stack bigint not null check (stack >= 0),
  status text not null default 'playing' check (status in ('playing', 'folded', 'all_in')),
  contribution bigint not null default 0 check (contribution >= 0),
  street_contribution bigint not null default 0 check (street_contribution >= 0),
  has_acted boolean not null default false,
  primary key (hand_id, user_id),
  unique (hand_id, seat_no)
);
grant select on public.poker_hand_players to authenticated;
grant all on public.poker_hand_players to service_role;
alter table public.poker_hand_players enable row level security;

create table public.poker_hand_cards (
  hand_id uuid not null references public.poker_hands(id) on delete cascade,
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  user_id uuid not null,
  cards text[] not null,
  primary key (hand_id, user_id),
  check (cardinality(cards) = 2)
);
grant select on public.poker_hand_cards to authenticated;
grant all on public.poker_hand_cards to service_role;
alter table public.poker_hand_cards enable row level security;

create table public.poker_hidden_decks (
  hand_id uuid primary key references public.poker_hands(id) on delete cascade,
  deck text[] not null,
  next_card smallint not null default 1
);
grant all on public.poker_hidden_decks to service_role;
alter table public.poker_hidden_decks enable row level security;

create table public.poker_actions (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  hand_id uuid not null references public.poker_hands(id) on delete cascade,
  user_id uuid not null,
  nickname text not null,
  action text not null check (action in ('small_blind', 'big_blind', 'check', 'call', 'bet', 'raise', 'fold', 'all_in', 'timeout')),
  amount bigint not null default 0 check (amount >= 0),
  created_at timestamptz not null default now()
);
grant select on public.poker_actions to authenticated;
grant all on public.poker_actions to service_role;
alter table public.poker_actions enable row level security;

create table public.poker_messages (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.poker_rooms(id) on delete cascade,
  user_id uuid not null,
  nickname text not null,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now()
);
grant select on public.poker_messages to authenticated;
grant all on public.poker_messages to service_role;
alter table public.poker_messages enable row level security;

create unique index poker_seats_room_seat_active_idx on public.poker_seats(room_id, seat_no) where left_at is null;
create index poker_seats_user_id_idx on public.poker_seats(user_id);
create index poker_rooms_lobby_idx on public.poker_rooms(status, is_private, created_at desc);
create index poker_hands_room_idx on public.poker_hands(room_id, hand_number desc);
create index poker_hand_players_room_user_idx on public.poker_hand_players(room_id, user_id);
create index poker_hand_cards_room_user_idx on public.poker_hand_cards(room_id, user_id);
create index poker_actions_room_created_idx on public.poker_actions(room_id, created_at desc);
create index poker_messages_room_created_idx on public.poker_messages(room_id, created_at desc);

create or replace function public.is_poker_member(_room uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.poker_seats s
    join public.poker_rooms r on r.id = s.room_id
    where s.room_id = _room and s.user_id = (select auth.uid())
      and s.left_at is null and r.expires_at > now() and r.status <> 'closed'
  )
$$;

create policy "poker rooms are listed or visible to members" on public.poker_rooms
for select to authenticated using (
  (select public.is_poker_member(id))
  or (not is_private and status = 'waiting' and expires_at > now())
);
create policy "poker seats are visible to room members" on public.poker_seats
for select to authenticated using ((select public.is_poker_member(room_id)));
create policy "poker hands are visible to room members" on public.poker_hands
for select to authenticated using ((select public.is_poker_member(room_id)));
create policy "poker hand players are visible to room members" on public.poker_hand_players
for select to authenticated using ((select public.is_poker_member(room_id)));
create policy "players see only their own hole cards" on public.poker_hand_cards
for select to authenticated using (
  user_id = (select auth.uid()) and (select public.is_poker_member(room_id))
);
create policy "poker actions are visible to room members" on public.poker_actions
for select to authenticated using ((select public.is_poker_member(room_id)));
create policy "poker chat is visible to room members" on public.poker_messages
for select to authenticated using ((select public.is_poker_member(room_id)));

create or replace function public.poker_draw_cards(_hand uuid, _count integer) returns text[]
language plpgsql security definer set search_path = public as $$
declare d public.poker_hidden_decks; result text[];
begin
  if _count < 1 or _count > 5 then raise exception 'Invalid number of cards'; end if;
  select * into d from public.poker_hidden_decks where hand_id = _hand for update;
  if d.hand_id is null or d.next_card + _count - 1 > 52 then raise exception 'Deck is exhausted'; end if;
  select array_agg(d.deck[n]) into result
    from generate_series(d.next_card, d.next_card + _count - 1) as n;
  update public.poker_hidden_decks set next_card = d.next_card + _count where hand_id = _hand;
  return result;
end $$;

create or replace function public.poker_room_preview(_room uuid, _actor uuid, _token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r public.poker_rooms; member boolean; host_name text; token_hash text; count_players integer;
begin
  if _actor is null then raise exception 'Sign in is required'; end if;
  select * into r from public.poker_rooms where id = _room;
  if r.id is null then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  select exists(select 1 from public.poker_seats where room_id = _room and user_id = _actor and left_at is null) into member;
  if r.expires_at <= now() or r.status = 'closed' then return jsonb_build_object('ok', false, 'reason', 'closed'); end if;
  if r.is_private and not member then
    select i.token_hash into token_hash from public.poker_invites i where i.room_id = _room;
    if token_hash is null or token_hash <> encode(extensions.digest(coalesce(_token, ''), 'sha256'), 'hex') then
      return jsonb_build_object('ok', false, 'reason', 'invalid');
    end if;
  end if;
  select count(*) into count_players from public.poker_seats where room_id = _room and left_at is null;
  if not member and count_players >= r.max_players then return jsonb_build_object('ok', false, 'reason', 'full'); end if;
  select nickname into host_name from public.poker_seats where room_id = _room and user_id = r.creator_id and left_at is null;
  return jsonb_build_object(
    'ok', true, 'member', member, 'host', coalesce(host_name, 'A friend'),
    'room', jsonb_build_object('id', r.id, 'name', r.name, 'is_private', r.is_private,
      'max_players', r.max_players, 'starting_chips', r.starting_chips,
      'small_blind', r.small_blind, 'big_blind', r.big_blind,
      'player_count', count_players, 'status', r.status)
  );
end $$;

create or replace function public.poker_create_room(
  _actor uuid, _name text, _is_private boolean, _max_players integer,
  _starting_chips bigint, _small_blind bigint, _big_blind bigint, _nickname text
) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare room_id uuid; token text; seat_no integer;
begin
  if _actor is null then raise exception 'Sign in is required'; end if;
  if char_length(trim(_name)) not between 2 and 48 then raise exception 'Room name must be 2–48 characters'; end if;
  if char_length(trim(_nickname)) not between 1 and 24 then raise exception 'Name must be 1–24 characters'; end if;
  if _max_players not between 2 and 9 then raise exception 'Choose between 2 and 9 seats'; end if;
  if _starting_chips not between 100 and 1000000 then raise exception 'Starting chips must be between 100 and 1,000,000'; end if;
  if _small_blind < 1 or _big_blind <= _small_blind or _starting_chips < _big_blind * 10 then
    raise exception 'Blinds must increase, and the starting stack must cover at least 10 big blinds';
  end if;
  if (select count(*) from public.poker_rooms where creator_id = _actor and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'Too many rooms created. Try again later.';
  end if;
  token := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.poker_rooms(creator_id, name, is_private, max_players, starting_chips, small_blind, big_blind, player_count)
  values (_actor, trim(_name), _is_private, _max_players, _starting_chips, _small_blind, _big_blind, 1)
  returning id into room_id;
  insert into public.poker_invites(room_id, token_hash)
  values (room_id, encode(extensions.digest(token, 'sha256'), 'hex'));
  insert into public.poker_seats(room_id, user_id, seat_no, nickname, chips)
  values (room_id, _actor, 1, trim(_nickname), _starting_chips);
  return jsonb_build_object('room_id', room_id, 'token', token);
end $$;

create or replace function public.poker_join_room(_actor uuid, _room uuid, _token text, _nickname text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare access jsonb; r public.poker_rooms; chosen integer; existing public.poker_seats;
begin
  if _actor is null then raise exception 'Sign in is required'; end if;
  if char_length(trim(_nickname)) not between 1 and 24 then raise exception 'Name must be 1–24 characters'; end if;
  perform pg_advisory_xact_lock(hashtext(_room::text));
  access := public.poker_room_preview(_room, _actor, _token);
  if coalesce((access->>'ok')::boolean, false) is not true then raise exception 'Cannot join: %', access->>'reason'; end if;
  select * into r from public.poker_rooms where id = _room for update;
  select * into existing from public.poker_seats where room_id = _room and user_id = _actor;
  if existing.id is not null and existing.left_at is null then
    update public.poker_seats set nickname = trim(_nickname), is_sitting_out = false, last_seen = now()
      where id = existing.id;
  else
    select n into chosen from generate_series(1, r.max_players) n
      where not exists (select 1 from public.poker_seats s where s.room_id = _room and s.seat_no = n and s.left_at is null)
      order by n limit 1;
    if chosen is null then raise exception 'This table is full'; end if;
    if existing.id is not null then
      update public.poker_seats set seat_no = chosen, nickname = trim(_nickname), is_sitting_out = false,
        left_at = null, last_seen = now() where id = existing.id;
    else
      insert into public.poker_seats(room_id, user_id, seat_no, nickname, chips)
      values (_room, _actor, chosen, trim(_nickname), r.starting_chips);
    end if;
  end if;
  update public.poker_rooms set player_count = (select count(*) from public.poker_seats where room_id = _room and left_at is null)
    where id = _room;
  return jsonb_build_object('room_id', _room);
end $$;

create or replace function public.poker_start_hand(_actor uuid, _room uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r public.poker_rooms; previous public.poker_hands; hand_id uuid; dealer integer; sb_seat integer; bb_seat integer;
  bb_user uuid; actor_seat integer; active_count integer; draw_index integer := 1; deck text[]; p record;
  post_amount bigint; stack_value bigint; sb_post bigint; bb_post bigint;
begin
  perform pg_advisory_xact_lock(hashtext(_room::text));
  select * into r from public.poker_rooms where id = _room for update;
  if r.id is null or r.expires_at <= now() or r.status = 'closed' then raise exception 'Room is unavailable'; end if;
  if not exists(select 1 from public.poker_seats where room_id = _room and user_id = _actor and left_at is null) then raise exception 'Not a room member'; end if;
  if r.current_hand_id is not null then
    select * into previous from public.poker_hands where id = r.current_hand_id;
    if previous.status <> 'complete' then raise exception 'The current hand is still in progress'; end if;
  end if;
  select count(*) into active_count from public.poker_seats
    where room_id = _room and left_at is null and not is_sitting_out and chips > 0;
  if active_count < 2 then raise exception 'At least two players with chips are needed'; end if;
  if r.dealer_seat is null or not exists(select 1 from public.poker_seats where room_id=_room and seat_no=r.dealer_seat and left_at is null and not is_sitting_out and chips>0) then
    select seat_no into dealer from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out and chips>0 order by seat_no limit 1;
  else
    select seat_no into dealer from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out and chips>0
      order by mod(seat_no-r.dealer_seat+r.max_players, r.max_players) limit 1;
  end if;
  if active_count = 2 then
    sb_seat := dealer;
    select seat_no into bb_seat from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out and chips>0 and seat_no<>dealer
      order by mod(seat_no-dealer+r.max_players, r.max_players) limit 1;
  else
    select seat_no into sb_seat from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out and chips>0 and seat_no<>dealer
      order by mod(seat_no-dealer+r.max_players, r.max_players) limit 1;
    select seat_no into bb_seat from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out and chips>0 and seat_no not in (dealer,sb_seat)
      order by mod(seat_no-sb_seat+r.max_players, r.max_players) limit 1;
  end if;
  insert into public.poker_hands(room_id, hand_number, status, min_raise, dealer_seat, small_blind, big_blind)
  values (_room, r.hand_number+1, 'preflop', r.big_blind, dealer, r.small_blind, r.big_blind) returning id into hand_id;
  insert into public.poker_hand_players(hand_id, room_id, user_id, seat_no, nickname, stack)
    select hand_id, _room, user_id, seat_no, nickname, chips from public.poker_seats
    where room_id=_room and left_at is null and not is_sitting_out and chips>0;
  select array_agg(rank || suit order by gen_random_uuid()) into deck
    from unnest(array['2','3','4','5','6','7','8','9','T','J','Q','K','A']) as ranks(rank)
    cross join unnest(array['c','d','h','s']) as suits(suit);
  insert into public.poker_hidden_decks(hand_id, deck, next_card) values (hand_id, deck, 1);
  for p in select user_id, seat_no from public.poker_hand_players where hand_id=hand_id order by mod(seat_no-dealer+r.max_players, r.max_players) loop
    insert into public.poker_hand_cards(hand_id, room_id, user_id, cards)
      values (hand_id, _room, p.user_id, array[deck[draw_index], deck[draw_index+1]]);
    draw_index := draw_index + 2;
  end loop;
  update public.poker_hidden_decks set next_card = draw_index where hand_id = hand_id;
  select user_id into bb_user from public.poker_hand_players where hand_id=hand_id and seat_no=bb_seat;
  foreach actor_seat in array array[sb_seat, bb_seat] loop
    select stack into stack_value from public.poker_hand_players where hand_id=hand_id and seat_no=actor_seat for update;
    post_amount := least(stack_value, case when actor_seat=sb_seat then r.small_blind else r.big_blind end);
    update public.poker_hand_players set stack=stack-post_amount, contribution=post_amount,
      street_contribution=post_amount, status=case when stack=post_amount then 'all_in' else status end
      where hand_id=hand_id and seat_no=actor_seat;
    update public.poker_seats s set chips=hp.stack from public.poker_hand_players hp
      where hp.hand_id=hand_id and hp.seat_no=actor_seat and s.room_id=_room and s.user_id=hp.user_id;
    insert into public.poker_actions(room_id, hand_id, user_id, nickname, action, amount)
      select _room, hand_id, hp.user_id, hp.nickname, case when actor_seat=sb_seat then 'small_blind' else 'big_blind' end, post_amount
      from public.poker_hand_players hp where hp.hand_id=hand_id and hp.seat_no=actor_seat;
    if actor_seat=sb_seat then sb_post:=post_amount; else bb_post:=post_amount; end if;
  end loop;
  update public.poker_hands set current_bet=bb_post, pot=sb_post+bb_post, turn_user_id=bb_user, action_deadline=now()+interval '45 seconds'
    where id=hand_id;
  update public.poker_rooms set current_hand_id=hand_id, hand_number=hand_number+1, dealer_seat=dealer,
    status='playing', player_count=(select count(*) from public.poker_seats where room_id=_room and left_at is null)
    where id=_room;
  return public.poker_progress_hand(hand_id) || jsonb_build_object('hand_id', hand_id);
end $$;

create or replace function public.poker_progress_hand(_hand uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands; r public.poker_rooms; pending integer; active_count integer; from_seat integer; next_user uuid; draw text[];
begin
  for step in 1..4 loop
    select * into h from public.poker_hands where id=_hand for update;
    if h.id is null then raise exception 'Hand not found'; end if;
    if h.status in ('showdown','complete') then return jsonb_build_object('showdown', h.status='showdown', 'status', h.status); end if;
    select * into r from public.poker_rooms where id=h.room_id;
    select count(*) into active_count from public.poker_hand_players where hand_id=_hand and status<>'folded';
    if active_count <= 1 then
      update public.poker_hands set status='showdown', turn_user_id=null, action_deadline=null where id=_hand;
      return jsonb_build_object('showdown', true, 'status', 'showdown');
    end if;
    select count(*) into pending from public.poker_hand_players
      where hand_id=_hand and status='playing' and stack>0 and (not has_acted or street_contribution<h.current_bet);
    if pending > 0 then
      select seat_no into from_seat from public.poker_hand_players where hand_id=_hand and user_id=h.turn_user_id;
      from_seat := coalesce(from_seat, h.dealer_seat);
      select user_id into next_user from public.poker_hand_players
        where hand_id=_hand and status='playing' and stack>0 and (not has_acted or street_contribution<h.current_bet)
        order by mod(seat_no-from_seat+r.max_players-1, r.max_players) limit 1;
      update public.poker_hands set turn_user_id=next_user, action_deadline=now()+interval '45 seconds' where id=_hand;
      return jsonb_build_object('showdown', false, 'status', h.status);
    end if;
    if h.status='river' then
      update public.poker_hands set status='showdown', turn_user_id=null, action_deadline=null where id=_hand;
      return jsonb_build_object('showdown', true, 'status', 'showdown');
    end if;
    if h.status='preflop' then draw := public.poker_draw_cards(_hand, 3);
    else draw := public.poker_draw_cards(_hand, 1); end if;
    update public.poker_hands set
      status=case when status='preflop' then 'flop' when status='flop' then 'turn' else 'river' end,
      board=board || draw, current_bet=0, min_raise=big_blind, turn_user_id=(select user_id from public.poker_hand_players where hand_id=_hand and seat_no=h.dealer_seat),
      action_deadline=now()+interval '45 seconds'
      where id=_hand;
    update public.poker_hand_players set street_contribution=0, has_acted=false where hand_id=_hand and status='playing';
  end loop;
  update public.poker_hands set status='showdown', turn_user_id=null, action_deadline=null where id=_hand;
  return jsonb_build_object('showdown', true, 'status', 'showdown');
end $$;

create or replace function public.poker_apply_action(_actor uuid, _room uuid, _action text, _amount bigint default 0) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands; hp public.poker_hand_players; room public.poker_rooms; to_call bigint; pay bigint;
  target bigint; previous_bet bigint; full_raise boolean := false; progress jsonb;
begin
  perform pg_advisory_xact_lock(hashtext(_room::text));
  select * into room from public.poker_rooms where id=_room for update;
  if room.id is null or room.expires_at<=now() or room.status='closed' then raise exception 'Room is unavailable'; end if;
  if not exists(select 1 from public.poker_seats where room_id=_room and user_id=_actor and left_at is null) then raise exception 'Not a room member'; end if;
  select * into h from public.poker_hands where id=room.current_hand_id for update;
  if h.id is null or h.status not in ('preflop','flop','turn','river') then raise exception 'No active hand'; end if;
  if h.turn_user_id is distinct from _actor then raise exception 'It is not your turn'; end if;
  select * into hp from public.poker_hand_players where hand_id=h.id and user_id=_actor for update;
  if hp.status<>'playing' or hp.stack<=0 then raise exception 'You cannot act in this hand'; end if;
  to_call := greatest(0, h.current_bet-hp.street_contribution);
  previous_bet := h.current_bet;
  if _action='fold' then
    update public.poker_hand_players set status='folded', has_acted=true where hand_id=h.id and user_id=_actor;
    pay := 0;
  elsif _action='check' then
    if to_call>0 then raise exception 'There is a bet to call'; end if;
    update public.poker_hand_players set has_acted=true where hand_id=h.id and user_id=_actor;
    pay := 0;
  elsif _action='call' then
    if to_call=0 then raise exception 'Nothing to call'; end if;
    pay := least(to_call, hp.stack);
    update public.poker_hand_players set stack=stack-pay, contribution=contribution+pay,
      street_contribution=street_contribution+pay, has_acted=true,
      status=case when stack=pay then 'all_in' else status end where hand_id=h.id and user_id=_actor;
  elsif _action in ('bet','raise') then
    target := _amount;
    if target<=0 or target>hp.street_contribution+hp.stack then raise exception 'Invalid bet amount'; end if;
    if hp.has_acted then raise exception 'Your raising rights have not reopened'; end if;
    if _action='bet' then
      if h.current_bet<>0 then raise exception 'Use raise when there is already a bet'; end if;
      if target<h.min_raise then raise exception 'The minimum bet is %', h.min_raise; end if;
    else
      if h.current_bet=0 or target<=h.current_bet then raise exception 'A raise must exceed the current bet'; end if;
      if target<h.current_bet+h.min_raise then raise exception 'A raise must increase the bet by at least %', h.min_raise; end if;
    end if;
    pay := target-hp.street_contribution;
    if pay>hp.stack then raise exception 'Use all-in to wager your full stack'; end if;
    full_raise := target-h.current_bet>=h.min_raise;
    update public.poker_hand_players set stack=stack-pay, contribution=contribution+pay,
      street_contribution=target, has_acted=true where hand_id=h.id and user_id=_actor;
  elsif _action='all_in' then
    pay := hp.stack;
    target := hp.street_contribution+pay;
    if target>h.current_bet and hp.has_acted then raise exception 'Your raising rights have not reopened'; end if;
    full_raise := target>h.current_bet and target-h.current_bet>=h.min_raise;
    update public.poker_hand_players set stack=0, contribution=contribution+pay,
      street_contribution=target, has_acted=true, status='all_in' where hand_id=h.id and user_id=_actor;
  else
    raise exception 'Unsupported action';
  end if;
  if _action in ('bet','raise','all_in') and target>previous_bet then
    update public.poker_hands set current_bet=target,
      min_raise=case when full_raise then target-previous_bet else min_raise end where id=h.id;
    if full_raise then
      update public.poker_hand_players set has_acted=false where hand_id=h.id and user_id<>_actor and status='playing';
      update public.poker_hand_players set has_acted=true where hand_id=h.id and user_id=_actor;
    end if;
  end if;
  update public.poker_seats s set chips=hp2.stack, last_seen=now()
    from public.poker_hand_players hp2 where hp2.hand_id=h.id and hp2.user_id=_actor and s.room_id=_room and s.user_id=_actor;
  update public.poker_actions set action='timeout' where false;
  insert into public.poker_actions(room_id, hand_id, user_id, nickname, action, amount)
  select _room, h.id, _actor, s.nickname, _action, pay from public.poker_seats s where s.room_id=_room and s.user_id=_actor;
  update public.poker_hands set pot=(select coalesce(sum(contribution),0) from public.poker_hand_players where hand_id=h.id),
    turn_user_id=_actor, action_deadline=now()+interval '45 seconds' where id=h.id;
  progress := public.poker_progress_hand(h.id);
  return progress || jsonb_build_object('hand_id',h.id,'action',_action,'paid',pay);
end $$;

create or replace function public.poker_advance_turn(_requester uuid, _room uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands; action_name text;
begin
  perform pg_advisory_xact_lock(hashtext(_room::text));
  if not exists(select 1 from public.poker_seats where room_id=_room and user_id=_requester and left_at is null) then raise exception 'Not a room member'; end if;
  select * into h from public.poker_hands where id=(select current_hand_id from public.poker_rooms where id=_room) for update;
  if h.id is null or h.status not in ('preflop','flop','turn','river') then return jsonb_build_object('advanced',false); end if;
  if h.action_deadline is null or h.action_deadline>now() then return jsonb_build_object('advanced',false); end if;
  if h.current_bet>(select street_contribution from public.poker_hand_players where hand_id=h.id and user_id=h.turn_user_id) then
    action_name := 'fold';
  else action_name := 'check'; end if;
  return public.poker_apply_action(h.turn_user_id, _room, action_name, 0) || jsonb_build_object('advanced',true);
end $$;

create or replace function public.poker_settle_hand(_hand uuid, _payouts jsonb, _result jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands; total_paid bigint; item record; player public.poker_hand_players;
begin
  select * into h from public.poker_hands where id=_hand for update;
  if h.id is null or h.status<>'showdown' then raise exception 'Hand is not ready to settle'; end if;
  if jsonb_typeof(_payouts)<>'object' then raise exception 'Invalid payout data'; end if;
  select coalesce(sum(value::bigint),0) into total_paid from jsonb_each_text(_payouts);
  if total_paid<>h.pot then raise exception 'Payout total does not match the pot'; end if;
  for item in select key::uuid as user_id, value::bigint as amount from jsonb_each_text(_payouts) loop
    if item.amount<0 then raise exception 'Invalid payout'; end if;
    select * into player from public.poker_hand_players where hand_id=_hand and user_id=item.user_id for update;
    if player.hand_id is null or player.status='folded' then raise exception 'A folded player cannot win'; end if;
    update public.poker_hand_players set stack=stack+item.amount where hand_id=_hand and user_id=item.user_id;
    update public.poker_seats set chips=(select stack from public.poker_hand_players where hand_id=_hand and user_id=item.user_id)
      where room_id=h.room_id and user_id=item.user_id;
  end loop;
  update public.poker_hands set status='complete', public_result=_result, turn_user_id=null, action_deadline=null, settled_at=now()
    where id=_hand;
  delete from public.poker_seats where room_id=h.room_id and left_at is not null;
  update public.poker_rooms set status='playing', player_count=(select count(*) from public.poker_seats where room_id=h.room_id and left_at is null)
    where id=h.room_id;
  return jsonb_build_object('settled',true,'hand_id',_hand);
end $$;

create or replace function public.poker_leave_room(_actor uuid, _room uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands; active boolean;
begin
  perform pg_advisory_xact_lock(hashtext(_room::text));
  if not exists(select 1 from public.poker_seats where room_id=_room and user_id=_actor and left_at is null) then
    return jsonb_build_object('left',true);
  end if;
  select * into h from public.poker_hands where id=(select current_hand_id from public.poker_rooms where id=_room) for update;
  active := h.id is not null and h.status in ('preflop','flop','turn','river','showdown');
  if active then
    update public.poker_hand_players set status='folded', has_acted=true where hand_id=h.id and user_id=_actor and status='playing';
    update public.poker_seats set left_at=now(), is_sitting_out=true where room_id=_room and user_id=_actor;
    if h.turn_user_id=_actor and h.status<>'showdown' then
      update public.poker_hands set turn_user_id=_actor where id=h.id;
      perform public.poker_progress_hand(h.id);
    end if;
  else
    update public.poker_seats set left_at=now(), is_sitting_out=true where room_id=_room and user_id=_actor;
    delete from public.poker_seats where room_id=_room and user_id=_actor;
  end if;
  update public.poker_rooms set player_count=(select count(*) from public.poker_seats where room_id=_room and left_at is null) where id=_room;
  return jsonb_build_object('left',true);
end $$;

create or replace function public.poker_set_sitting_out(_actor uuid, _room uuid, _sitting_out boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare h public.poker_hands;
begin
  perform pg_advisory_xact_lock(hashtext(_room::text));
  update public.poker_seats set is_sitting_out=_sitting_out, last_seen=now()
    where room_id=_room and user_id=_actor and left_at is null;
  if not found then raise exception 'Not a room member'; end if;
  if _sitting_out then
    select * into h from public.poker_hands where id=(select current_hand_id from public.poker_rooms where id=_room) for update;
    if h.id is not null and h.status in ('preflop','flop','turn','river') then
      update public.poker_hand_players set status='folded', has_acted=true where hand_id=h.id and user_id=_actor and status='playing';
      if h.turn_user_id=_actor then
        update public.poker_hands set turn_user_id=_actor where id=h.id;
        perform public.poker_progress_hand(h.id);
      end if;
    end if;
  end if;
  update public.poker_rooms set player_count=(select count(*) from public.poker_seats where room_id=_room and left_at is null and not is_sitting_out)
    where id=_room;
  return jsonb_build_object('sitting_out',_sitting_out);
end $$;

create or replace function public.poker_post_message(_actor uuid, _room uuid, _body text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n text; message_id uuid;
begin
  if char_length(trim(_body)) not between 1 and 500 then raise exception 'Message must be 1–500 characters'; end if;
  select nickname into n from public.poker_seats where room_id=_room and user_id=_actor and left_at is null;
  if n is null then raise exception 'Not a room member'; end if;
  if (select count(*) from public.poker_messages where user_id=_actor and created_at>now()-interval '10 seconds')>=8 then
    raise exception 'Slow down a little';
  end if;
  insert into public.poker_messages(room_id,user_id,nickname,body) values (_room,_actor,n,trim(_body)) returning id into message_id;
  return jsonb_build_object('id',message_id);
end $$;

revoke all on function public.poker_draw_cards(uuid,integer), public.poker_room_preview(uuid,uuid,text),
  public.poker_create_room(uuid,text,boolean,integer,bigint,bigint,bigint,text), public.poker_join_room(uuid,uuid,text,text),
  public.poker_start_hand(uuid,uuid), public.poker_progress_hand(uuid), public.poker_apply_action(uuid,uuid,text,bigint),
  public.poker_advance_turn(uuid,uuid), public.poker_settle_hand(uuid,jsonb,jsonb), public.poker_leave_room(uuid,uuid),
  public.poker_set_sitting_out(uuid,uuid,boolean), public.poker_post_message(uuid,uuid,text)
from public, anon, authenticated;
revoke all on function public.is_poker_member(uuid) from public, anon;
grant execute on function public.is_poker_member(uuid) to authenticated, service_role;
grant execute on function public.poker_room_preview(uuid,uuid,text),
  public.poker_create_room(uuid,text,boolean,integer,bigint,bigint,bigint,text), public.poker_join_room(uuid,uuid,text,text),
  public.poker_start_hand(uuid,uuid), public.poker_apply_action(uuid,uuid,text,bigint), public.poker_advance_turn(uuid,uuid),
  public.poker_settle_hand(uuid,jsonb,jsonb), public.poker_leave_room(uuid,uuid),
  public.poker_set_sitting_out(uuid,uuid,boolean), public.poker_post_message(uuid,uuid,text)
to service_role;

alter publication supabase_realtime add table public.poker_rooms, public.poker_seats, public.poker_hands,
  public.poker_hand_players, public.poker_hand_cards, public.poker_actions, public.poker_messages;
