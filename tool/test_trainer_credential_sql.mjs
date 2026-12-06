// Executes production SQL with real PostgreSQL semantics in a disposable DB.
// npm install --prefix .dart_tool/workspace-security --no-audit --no-fund @electric-sql/pglite@0.5.8
// node tool/test_trainer_credential_sql.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { PGlite } from '../.dart_tool/workspace-security/node_modules/@electric-sql/pglite/dist/index.js';

const db = new PGlite();
const uid = '11111111-1111-4111-8111-111111111111';
const other = '22222222-2222-4222-8222-222222222222';
const administrator = '33333333-3333-4333-8333-333333333333';
const path = `${uid}/pending/44444444-4444-4444-8444-444444444444/`;
const documents = [{ doc_type: 'national', file_path: path + 'national.jpg' }, { doc_type: 'id', file_path: path + 'id.jpg' }];
const migration = 'supabase/migrations/20261027120000_trainer_credential_verification.sql';
const oldSource = readFileSync('supabase/migrations/20260816032841_trainer_application_document_upload.sql', 'utf8');
const start = oldSource.indexOf('create or replace function private.submit_trainer_application(');
const end = oldSource.indexOf('$function$;', oldSource.indexOf('as $function$', start)) + '$function$;'.length;
let checks = 0;
async function check(name, run) { await run(); checks++; console.log(`PASS ${name}`); }
async function role(name, user = uid, active = true) {
  await db.exec(`reset role; set role ${name}`);
  await db.query("select set_config('test.user_id', $1, false), set_config('test.active', $2, false)", [user, String(active)]);
}
async function rpc(name, args) {
  return (await db.query(`select public.${name}(${args.map((_, index) => '$' + (index + 1)).join(',')}) result`, args)).rows[0].result;
}
async function denied(action, code = '42501') { await assert.rejects(action, error => error.code === code); }
const reserve = (owner = uid) => rpc('reserve_trainer_credential_verification', [owner, '홍길동', '00123456', 'LSC2']);
const submit = (id, name = '홍길동', number = '00123456', code = 'LSC2', docs = documents) => rpc('submit_trainer_application_verified', [name, number, JSON.stringify(docs), code, id]);

try {
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema private; create schema auth; create schema storage;
    grant usage on schema public,private,auth,storage to anon,authenticated,service_role;
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.user_id',true),'')::uuid $$;
    create function private.has_active_app_session() returns boolean language sql stable as $$ select coalesce(current_setting('test.active',true),'true') = 'true' $$;
    create function public.is_admin() returns boolean language sql stable as $$ select auth.uid() = '${administrator}'::uuid $$;
    create table public.users(id uuid primary key);
    insert into users values('${uid}'),('${other}'),('${administrator}');
    create table public.trainers(id uuid primary key default gen_random_uuid(),user_id uuid unique,display_name text,status text,is_public boolean,verified_badge boolean,updated_at timestamptz);
    create table public.trainer_applications(id uuid primary key default gen_random_uuid(),trainer_id uuid,user_id uuid,name text,submitted_at timestamptz,sla_due_at timestamptz,status text,reject_reason text,reviewer_id uuid,reviewed_at timestamptz,updated_at timestamptz);
    create unique index trainer_applications_one_pending_per_user on public.trainer_applications(user_id) where status='pending' and user_id is not null;
    create table public.trainer_certifications(id uuid primary key default gen_random_uuid(),trainer_id uuid,title text,credential_number text,verification_status text,created_at timestamptz,updated_at timestamptz);
    create unique index trainer_certifications_credential_unique on public.trainer_certifications(trainer_id,credential_number) where credential_number is not null;
    create table public.trainer_documents(id uuid primary key default gen_random_uuid(),trainer_id uuid,application_id uuid,doc_type text,file_path text,review_status text,uploaded_at timestamptz);
    create table storage.objects(bucket_id text,name text,owner uuid,owner_id text,metadata jsonb);
    insert into storage.objects values
      ('trainer-documents','${path}national.jpg','${uid}','${uid}','{"mimetype":"image/jpeg","size":100}'),
      ('trainer-documents','${path}id.jpg','${uid}','${uid}','{"mimetype":"image/jpeg","size":100}');
    grant all on all tables in schema public to service_role;
  `);
  // Execute the unchanged existing submission function, not a mock of its
  // document ownership checks, followed by the entire new migration.
  await db.exec(oldSource.slice(start, end));
  await db.exec(readFileSync(migration, 'utf8'));

  await role('anon');
  await check('anonymous reads and calls are denied', async () => {
    await denied(() => db.query('select * from public.trainer_credential_verifications'));
    await denied(() => reserve());
    await denied(() => submit(null));
  });
  await role('authenticated');
  await check('clients cannot forge or edit service evidence', async () => {
    await denied(() => reserve());
    await denied(() => db.query("insert into public.trainer_credential_verifications(user_id,holder_name,credential_number,qualification_code,status) values($1,'홍길동','00123456','LSC2','matched')", [uid]));
    await denied(() => db.query("update public.trainer_credential_verifications set status='matched'"));
  });
  await role('service_role');
  const id = await reserve();
  const otherId = await reserve(other);
  await db.query("update public.trainer_credential_verifications set status='matched', message='공단에서 확인됐어요.' where id=$1", [id]);
  await role('authenticated');
  await check('RLS isolates owners and permits an active admin', async () => {
    assert.equal((await db.query('select * from public.trainer_credential_verifications')).rows.length, 1);
    await role('authenticated', administrator);
    assert.equal((await db.query('select * from public.trainer_credential_verifications')).rows.length, 2);
    await role('authenticated', uid, false);
    assert.equal((await db.query('select * from public.trainer_credential_verifications')).rows.length, 0);
    await denied(() => submit(id));
    await role('authenticated');
  });
  await check('evidence must match owner, name, number and qualification', async () => {
    await denied(() => submit(otherId), '22023');
    await denied(() => submit(id, '다른사람'), '22023');
    await denied(() => submit(id, '홍길동', '123456'), '22023');
    await denied(() => submit(id, '홍길동', '00123456', 'PSC2'), '22023');
    await denied(() => submit(id, '홍길동', '00123456', null), '22023');
    await role('service_role');
    assert.equal((await db.query('select * from public.trainer_applications')).rows.length, 0);
    await db.query("update public.trainer_credential_verifications set checked_at=now()-interval '25 hours' where id=$1", [id]);
    await role('authenticated');
    await denied(() => submit(id), '22023');
    await role('service_role');
    await db.query('update public.trainer_credential_verifications set checked_at=now() where id=$1', [id]);
    await role('authenticated');
  });
  let application;
  await check('trusted results attach atomically and remain pending', async () => {
    application = (await submit(id)).application_id;
    await role('service_role');
    const row = (await db.query('select * from public.trainer_applications where id=$1', [application])).rows[0];
    assert.equal(row.credential_verification_id, id);
    assert.equal(row.credential_number, '00123456');
    assert.equal(row.qualification_code, 'LSC2');
    assert.equal(row.status, 'pending');
    const trainer = (await db.query('select * from public.trainers')).rows[0];
    assert.equal(trainer.status, 'pending');
    assert.equal(trainer.verified_badge, false);
    assert.equal((await db.query('select * from public.trainer_documents where application_id=$1', [application])).rows.length, 2);
    await role('authenticated');
  });
  await check('the original mandatory evidence and ownership rules still run', async () => {
    await denied(() => submit(id, '홍길동', '00123456', 'LSC2', documents.slice(0, 1)), '22023');
    await denied(() => submit(id, '홍길동', '00123456', 'LSC2', documents.map(doc => ({ ...doc, file_path: doc.file_path.replace(uid, other) }))), '22023');
    await role('service_role');
    assert.equal((await db.query('select credential_verification_id from public.trainer_applications where id=$1', [application])).rows[0].credential_verification_id, id);
    await role('authenticated');
  });
  await check('old clients replacing pending evidence clear the previous link', async () => {
    await db.query('select private.submit_trainer_application($1,$2,$3)', ['홍길동', '12345678', JSON.stringify(documents)]);
    await role('service_role');
    const row = (await db.query('select * from public.trainer_applications where id=$1', [application])).rows[0];
    assert.equal(row.credential_verification_id, null);
    assert.equal(row.qualification_code, null);
    assert.equal(row.credential_number, null);
    await role('authenticated');
  });
  await check('a result cannot be recycled from a completed review', async () => {
    await submit(id);
    await role('service_role');
    await db.query("update public.trainer_applications set status='rejected' where id=$1", [application]);
    await role('authenticated');
    await denied(() => submit(id), '22023');
    // Manual review and unknown verification remain valid paths.
    const manual = await submit(null);
    assert.notEqual(manual.application_id, application);
  });
  await role('service_role');
  await check('quotas persist across calls and reject the sixth per minute', async () => {
    for (let index = 0; index < 4; index++) await reserve();
    await denied(() => reserve(), 'P0001');
    await db.query("update public.trainer_credential_verifications set created_at=now()-interval '2 minutes' where user_id=$1", [uid]);
    for (let index = 0; index < 25; index++) {
      await reserve();
      await db.query("update public.trainer_credential_verifications set created_at=now()-interval '2 minutes' where user_id=$1", [uid]);
    }
    await denied(() => reserve(), 'P0001');
  });
  console.log(`PASS: ${checks} credential PostgreSQL migration, RLS, trusted linkage, legacy resubmission, manual review and quota checks`);
} finally {
  await db.close();
}
