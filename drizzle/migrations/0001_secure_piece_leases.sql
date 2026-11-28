create or replace function public.drop_piece(_session uuid, _idx int, _x real, _y real) returns json
language plpgsql security definer set search_path = public as $$
declare s puzzle_sessions; p pieces; ph real; _locked boolean := false; _left int;
begin
 select * into s from puzzle_sessions where id = _session;
 if not public.is_member(s.room_id) then raise exception 'Not a member'; end if;
 perform 1 from rooms where id = s.room_id and expires_at > now();
 if not found then raise exception 'Room expired'; end if;
 perform pg_advisory_xact_lock(hashtext(_session::text));
 select * into p from pieces where session_id = _session and idx = _idx for update;
 if p.idx is null then raise exception 'Unknown piece'; end if;
 if p.locked then return json_build_object('locked',true,'x',p.x,'y',p.y,'version',p.version); end if;
 if p.held_by is distinct from auth.uid() or p.held_until is null or p.held_until <= now() then
 return json_build_object('rejected',true,'x',p.x,'y',p.y,'version',p.version); end if;
 if _x::text in ('NaN','Infinity','-Infinity') or _y::text in ('NaN','Infinity','-Infinity') then raise exception 'Invalid coordinates'; end if;
 ph := 1000 / s.aspect;
 _x := greatest(-900,least(1700,_x)); _y := greatest(-0.9*ph,least(1.8*ph-ph/10,_y));
 if sqrt(power(_x-p.correct_x,2)+power(_y-p.correct_y,2)) < 28 then
 _x := p.correct_x; _y := p.correct_y; _locked := true; end if;
 update pieces set x=_x,y=_y,locked=_locked,held_by=null,held_until=null,version=version+1 where session_id=_session and idx=_idx returning * into p;
 if _locked then
 select count(*) into _left from pieces where session_id=_session and not locked;
 if _left=0 then update puzzle_sessions set completed_at=now() where id=_session and completed_at is null; end if;
 end if;
 return json_build_object('locked',_locked,'x',_x,'y',_y,'version',p.version);
end $$;
create or replace function public.is_member(_room uuid) returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from participants p join rooms r on r.id=p.room_id where p.room_id=_room and p.user_id=auth.uid() and r.expires_at>now())
$$;
create policy "room members receive transient events" on realtime.messages for select to authenticated using (
 realtime.topic() like 'room:%' and public.is_member(split_part(realtime.topic(),':',2)::uuid));
create policy "room members send transient events" on realtime.messages for insert to authenticated with check (
 realtime.topic() like 'room:%' and public.is_member(split_part(realtime.topic(),':',2)::uuid));