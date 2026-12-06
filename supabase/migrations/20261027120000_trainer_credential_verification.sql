-- External registry checks are evidence for a human review, never role grants.
-- Only the authenticated edge service can write a result. Applicants/admins
-- may read their permitted evidence; no images or rendered URLs are stored.
create table public.trainer_credential_verifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  holder_name text not null check (char_length(holder_name) between 1 and 100),
  credential_number text not null check (credential_number ~ '^[0-9]{1,8}$'),
  qualification_code text not null check (qualification_code in (
    'PSC1', 'PSC2', 'LSC1', 'LSC2', 'HEXM', 'DSC1', 'DSC2', 'YUSC', 'OLSC'
  )),
  status text not null default 'unavailable' check (status in (
    'matched', 'not_found', 'administrative_action', 'unavailable'
  )),
  message text not null default '조회가 완료되지 않았어요. 관리자가 서류로 확인해요.',
  details jsonb not null default '[]'::jsonb check (jsonb_typeof(details) = 'array'),
  checked_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index trainer_credential_verifications_owner_time_idx
  on public.trainer_credential_verifications(user_id, created_at desc);
alter table public.trainer_credential_verifications enable row level security;
revoke all on public.trainer_credential_verifications from public, anon, authenticated;
grant select on public.trainer_credential_verifications to authenticated;
grant all on public.trainer_credential_verifications to service_role;
create policy trainer_credential_verifications_owner_admin_read
  on public.trainer_credential_verifications for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_admin()));
create policy app_active_session
  on public.trainer_credential_verifications as restrictive for all to authenticated
  using ((select private.has_active_app_session()))
  with check ((select private.has_active_app_session()));

alter table public.trainer_applications
  add column qualification_code text check (qualification_code is null or qualification_code in (
    'PSC1', 'PSC2', 'LSC1', 'LSC2', 'HEXM', 'DSC1', 'DSC2', 'YUSC', 'OLSC'
  )),
  add column credential_number text,
  add column credential_verification_id uuid
    references public.trainer_credential_verifications(id);
create unique index trainer_applications_credential_verification_uidx
  on public.trainer_applications(credential_verification_id)
  where credential_verification_id is not null;

-- A legacy client may replace the pending application's documents. Clear its
-- previous evidence in that same transaction; the new checked wrapper attaches
-- a fresh matching result only after the existing submission RPC succeeds.
create function private.clear_replaced_trainer_credential_evidence()
returns trigger language plpgsql security invoker set search_path = '' as $function$
begin
  new.qualification_code := null;
  new.credential_number := null;
  new.credential_verification_id := null;
  return new;
end
$function$;
create trigger clear_replaced_trainer_credential_evidence
  before update of name, submitted_at on public.trainer_applications
  for each row execute function private.clear_replaced_trainer_credential_evidence();

-- Called only with a service key after the edge has validated getUser(token).
-- Lock/count before the external call so parallel requests cannot skip quotas.
create function public.reserve_trainer_credential_verification(
  owner_id uuid, holder_name text, credential_number text, qualification_code text
)
returns uuid language plpgsql security definer set search_path = '' as $function$
declare
  v_id uuid;
begin
  if owner_id is null or holder_name is null or btrim(holder_name) = ''
     or octet_length(btrim(holder_name)) > 60
     or credential_number is null or credential_number !~ '^[0-9]{1,8}$'
     or qualification_code is null or qualification_code not in (
       'PSC1', 'PSC2', 'LSC1', 'LSC2', 'HEXM', 'DSC1', 'DSC2', 'YUSC', 'OLSC'
     ) then
    raise exception using errcode = '22023', message = 'Invalid credential check input';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('trainer-credential:' || owner_id::text, 0));
  if (select count(*) from public.trainer_credential_verifications c
      where c.user_id = owner_id and c.created_at > now() - interval '1 minute') >= 5
     or (select count(*) from public.trainer_credential_verifications c
      where c.user_id = owner_id and c.created_at > now() - interval '1 day') >= 30 then
    raise exception using errcode = 'P0001', message = 'Credential lookup rate limit';
  end if;
  insert into public.trainer_credential_verifications(
    user_id, holder_name, credential_number, qualification_code
  ) values (owner_id, btrim(holder_name), credential_number, qualification_code)
  returning id into v_id;
  return v_id;
end
$function$;
revoke all on function public.reserve_trainer_credential_verification(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.reserve_trainer_credential_verification(uuid, text, text, text)
  to service_role;

create function private.submit_trainer_application_verified(
  p_name text, p_certification_number text, p_documents jsonb,
  p_qualification_code text, p_credential_verification_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_user_id uuid := auth.uid();
  v_check public.trainer_credential_verifications%rowtype;
  v_result jsonb;
  v_application_id uuid;
begin
  if v_user_id is null or not private.has_active_app_session() then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  if p_qualification_code is not null then
    if p_qualification_code not in (
      'PSC1', 'PSC2', 'LSC1', 'LSC2', 'HEXM', 'DSC1', 'DSC2', 'YUSC', 'OLSC'
    ) or jsonb_typeof(p_documents) is distinct from 'array' then
      raise exception using errcode = '22023', message = 'Invalid national qualification';
    end if;
    if not exists (select 1 from jsonb_array_elements(p_documents) d
        where d ->> 'doc_type' = 'national') then
      raise exception using errcode = '22023', message = 'National certificate evidence is required';
    end if;
  end if;
  if p_credential_verification_id is not null then
    select * into v_check from public.trainer_credential_verifications c
      where c.id = p_credential_verification_id for update;
    if not found or v_check.user_id <> v_user_id
       or v_check.holder_name is distinct from btrim(p_name)
       or v_check.credential_number is distinct from btrim(p_certification_number)
       or v_check.qualification_code is distinct from p_qualification_code
       or v_check.checked_at < now() - interval '24 hours'
       or exists (select 1 from public.trainer_applications a
         where a.credential_verification_id = p_credential_verification_id
           and (a.user_id <> v_user_id or a.status <> 'pending')) then
      raise exception using errcode = '22023', message = 'Credential evidence does not match this application';
    end if;
  end if;
  -- All existing ownership, private Storage, mandatory-document, transaction
  -- and pending-state rules stay in the original domain RPC.
  v_result := private.submit_trainer_application(p_name, p_certification_number, p_documents);
  v_application_id := (v_result ->> 'application_id')::uuid;
  update public.trainer_applications
    set qualification_code = p_qualification_code,
        credential_number = btrim(p_certification_number),
        credential_verification_id = p_credential_verification_id
    where id = v_application_id and user_id = v_user_id and status = 'pending';
  return v_result;
end
$function$;

create function public.submit_trainer_application_verified(
  name text, certification_number text, documents jsonb,
  qualification_code text, credential_verification_id uuid
)
returns jsonb language sql volatile security invoker set search_path = '' as $function$
  select private.submit_trainer_application_verified($1, $2, $3, $4, $5);
$function$;
revoke all on function private.submit_trainer_application_verified(text, text, jsonb, text, uuid)
  from public, anon;
revoke all on function public.submit_trainer_application_verified(text, text, jsonb, text, uuid)
  from public, anon;
grant execute on function private.submit_trainer_application_verified(text, text, jsonb, text, uuid),
  public.submit_trainer_application_verified(text, text, jsonb, text, uuid)
  to authenticated, service_role;

notify pgrst, 'reload schema';
