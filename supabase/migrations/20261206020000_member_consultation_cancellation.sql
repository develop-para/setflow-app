begin;

-- Retain the status checks of installations with a legacy consultation schema.
do $migration$
declare
  status_check record;
begin
  for status_check in
    select c.conname, c.convalidated, c.connoinherit,
           pg_catalog.pg_get_expr(c.conbin, c.conrelid) as expression
    from pg_catalog.pg_constraint c
    join pg_catalog.pg_attribute a on a.attrelid = c.conrelid
      and a.attname = 'status' and c.conkey = array[a.attnum]
    where c.conrelid = 'public.consultations'::regclass and c.contype = 'c'
  loop
    execute format('alter table public.consultations drop constraint %I', status_check.conname);
    execute format(
      'alter table public.consultations add constraint %I check ((%s) or status = %L)%s%s',
      status_check.conname, status_check.expression, 'cancelled',
      case when status_check.connoinherit then ' no inherit' else '' end,
      case when status_check.convalidated then '' else ' not valid' end
    );
  end loop;
end
$migration$;

create or replace function private.cancel_business_consultation(p_consultation_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_status text;
  v_cancelled_at timestamptz;
begin
  if v_user_id is null or not private.has_active_app_session() then
    raise exception using errcode = '42501', message = 'An active account session is required';
  end if;

  select c.status into v_status
  from public.consultations c
  where c.id = p_consultation_id and c.user_id = v_user_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Consultation owner access required';
  end if;
  if v_status = 'cancelled' then
    return;
  end if;
  if v_status is null or v_status not in ('pending', 'assigned') then
    raise exception using errcode = '23514', message = 'Only an active consultation can be cancelled';
  end if;

  v_cancelled_at := clock_timestamp();
  update public.consultations
    set status = 'cancelled', is_read = true
    where id = p_consultation_id;

  update public.consultation_recommendation_profile_shares
    set revoked_at = v_cancelled_at
    where consultation_id = p_consultation_id and revoked_at is null;

  -- Pending initial requests are tied to the consultation. Existing coaching
  -- connections and trainer transfers have their own consent and lifecycle.
  update public.coaching_management_links
    set status = 'ended', ended_at = v_cancelled_at
    where consultation_id = p_consultation_id and status = 'pending'
      and source_link_id is null;
end
$function$;

create or replace function public.cancel_business_consultation(consultation_id uuid)
returns void
language sql
volatile
security invoker
set search_path = ''
as $function$
  select private.cancel_business_consultation($1);
$function$;

revoke all on function private.cancel_business_consultation(uuid) from public, anon;
grant execute on function private.cancel_business_consultation(uuid) to authenticated;
revoke all on function public.cancel_business_consultation(uuid) from public, anon;
grant execute on function public.cancel_business_consultation(uuid) to authenticated;

-- Guard all message writers, including the legacy reply endpoint. The row lock
-- also serializes the initial management-link request with cancellation.
create or replace function private.require_open_consultation_for_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_status text;
begin
  select c.status into v_status
  from public.consultations c where c.id = new.consultation_id
  for update;
  if v_status = 'cancelled' then
    raise exception using errcode = '23514', message = 'Consultation is cancelled';
  end if;
  return new;
end
$function$;

revoke all on function private.require_open_consultation_for_insert() from public, anon, authenticated;

create trigger consultation_messages_require_open_consultation
before insert on public.consultation_messages
for each row execute function private.require_open_consultation_for_insert();

create trigger coaching_management_links_require_open_consultation
before insert on public.coaching_management_links
for each row when (new.source_link_id is null)
execute function private.require_open_consultation_for_insert();

commit;
