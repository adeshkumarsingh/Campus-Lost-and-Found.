const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { PGlite } = require(process.argv[2] || "@electric-sql/pglite");

async function run() {
  const db = new PGlite();
  try {
    await db.exec(`
      create role anon; create role authenticated; create role service_role;
      create schema auth; create schema storage;
      grant usage on schema auth, storage to anon, authenticated, service_role;
      create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,raw_user_meta_data jsonb default '{}');
      create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
      create table storage.buckets(id text primary key,name text,public boolean,file_size_limit integer,allowed_mime_types text[]);
      create table storage.objects(bucket_id text,name text,primary key(bucket_id,name));
      alter table storage.objects enable row level security;
      grant select, insert, delete on storage.objects to authenticated;
      create function storage.foldername(name text) returns text[] language sql immutable as $$select (string_to_array(name,'/'))[1:cardinality(string_to_array(name,'/'))-1]$$;
    `);
    const id = (n) => "00000000-0000-4000-8000-" + String(n).padStart(12,"0");
    const former = id(4);
    const legacyReport = id(2000);
    const migrations = path.resolve(__dirname, "../supabase/migrations");
    for (const file of fs.readdirSync(migrations).filter((f) => f.endsWith(".sql")).sort()) {
      if (file.includes("0015_two_staff_roles")) {
        await db.query("insert into auth.users values ($1,'former@example.test',now(),'{}')",[former]);
        await db.query("update public.campus_profiles set role='appointed_admin' where user_id=$1",[former]);
        await db.query("insert into public.campus_staff_groups values ($1,'lpu')",[former]);
      }
      if (file.includes("0022_six_digit_report_ids")) {
        await db.query("insert into public.campus_reports(id,created_by,campus,kind,title,category,location,incident_date,description,status) values ($1,$2,'lpu','lost','Legacy item','Other','Library',current_date,'Sample','returned')",[legacyReport,former]);
      }
      try { await db.exec(fs.readFileSync(path.join(migrations, file), "utf8")); }
      catch (error) { throw new Error(file + ": " + error.message); }
    }
    const legacyNumber = (await db.query("select report_number from public.campus_reports where id=$1",[legacyReport])).rows[0].report_number;
    assert.match(String(legacyNumber),/^\d{6}$/);
    const [finder, owner, guard, other, admin, newStaff] = [1,2,3,5,6,7].map(id);
    for (const [user,email,mobile,registration] of [
      [finder,"finder@lpu.in","919123456701","FINDER-1"], [owner,"owner@lpu.in","919123456702","OWNER-1"],
      [guard,"guard@example.test"],
      [other,"student@name.university.in","919123456705","OTHER-1"],
      [admin,"admin@example.test"], [newStaff,"new-guard@example.test"],
    ]) {
      const metadata = mobile ? { campus_student: true, mobile, registration_number: registration } : {};
      await db.query("insert into auth.users values ($1,$2,now(),$3)",[user,email,metadata]);
    }
    await db.query("update public.campus_profiles set role='security_official' where user_id=$1",[guard]);
    await db.query("update public.campus_profiles set role='main_admin' where user_id=$1",[admin]);
    await db.query("insert into public.campus_staff_groups values ($1,'lpu'),($2,'lpu')",[guard,admin]);
    const query = async (user, sql, args = []) => {
      await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user || ""]);
      await db.exec("set role " + (user ? "authenticated" : "anon"));
      try { return (await db.query(sql,args)).rows; }
      finally { await db.exec("reset role"); }
    };
    const scalar = async (...args) => Object.values((await query(...args))[0])[0];
    const today = (await db.query("select timezone('Asia/Kolkata',now())::date::text as day")).rows[0].day;
    const report = (user, reportId, kind, photo = null, date = today) => scalar(user,
      "select public.campus_create_report($1,$2,'Blue bag','Bags','Library',$3,'Sample item','Hidden mark','Blue',null,$4,true)",
      [reportId, kind, date, photo]);
    assert.equal(await scalar(guard,"select campus from public.campus_account_scope()"),"lpu");
    assert.equal(await scalar(other,"select campus from public.campus_account_scope()"),"name-university");
    assert.equal((await query(former,"select * from public.campus_account_scope()")).length,0);
    assert.equal((await query(former,"select * from public.campus_profiles")).length,0);
    await assert.rejects(query(former,"select public.campus_change_my_mobile('9999999999')"), /unavailable/);
    await assert.rejects(query(admin,"select public.campus_admin_assign('new-guard@example.test','appointed_admin')"), /Security Officer/);
    await assert.rejects(query(guard,"select public.campus_admin_assign('new-guard@example.test','security_official')"), /Main Admin/);
    await assert.rejects(query(admin,"select public.campus_admin_assign('student@name.university.in','security_official')"), /verified staff/);
    await query(admin,"select public.campus_admin_assign('new-guard@example.test','security_official')");
    assert.equal(await scalar(newStaff,"select campus from public.campus_account_scope()"),"lpu");
    await query(admin,"select public.campus_admin_save_settings('+91 1234567890',false)");
    assert.equal(await scalar(admin,"select security_phone from public.campus_admin_settings()"),"+911234567890");
    const foundDocument = id(80), documentPhoto = "lpu/" + owner + "/" + foundDocument;
    await query(owner,"insert into storage.objects values ('campus-report-photos',$1)",[documentPhoto]);
    await query(owner,"select public.campus_create_report($1,'found','College ID','ID cards','Library',$2,'Sample ID','Private clue','',null,$3,true)",[foundDocument,today,documentPhoto]);
    assert.equal((await query(guard,"select * from public.campus_my_notifications()")).filter((row)=>row.message.startsWith("Priority document")).length,1);
    assert.equal((await query(other,"select * from public.campus_my_notifications()")).length,0);
    await assert.rejects(query(null,"select * from public.campus_list_reports('lost')"), /permission denied/);
    await assert.rejects(report(finder,id(8),"found",null,"2099-01-01"), /earlier date/);
    const lost = id(9), photo = "lpu/" + owner + "/" + lost;
    await query(owner,"insert into storage.objects values ('campus-report-photos',$1)",[photo]);
    await report(owner,lost,"lost",photo);
    const lostNumber = await scalar(owner,"select report_number from public.campus_report_numbers(array[$1::uuid])",[lost]);
    assert.match(String(lostNumber),/^\d{6}$/);
    assert.equal(await scalar(owner,"select public.campus_found_report_by_number($1)",[lostNumber]),null);
    assert.equal((await query(other,"select * from public.campus_list_reports('lost')")).length,0);
    assert.equal((await query(other,"select * from storage.objects where name=$1",[photo])).length,0);
    assert.equal((await query(finder,"select * from storage.objects where name=$1",[photo])).length,1);
    await query(owner,"select public.campus_set_watch($1,true)",[lost]);
    const found = id(10), foundPhoto = "lpu/" + finder + "/" + found;
    await query(finder,"insert into storage.objects values ('campus-report-photos',$1)",[foundPhoto]);
    await report(finder,found,"found",foundPhoto);
    const foundNumber = await scalar(finder,"select report_number from public.campus_report_numbers(array[$1::uuid])",[found]);
    assert.match(String(foundNumber),/^\d{6}$/);
    assert.equal(await scalar(guard,"select report_number from public.campus_report_numbers(array[$1::uuid])",[found]),foundNumber);
    assert.equal((await query(other,"select * from public.campus_report_numbers(array[$1::uuid])",[found])).length,0);
    assert.notEqual(foundNumber,lostNumber);
    assert.equal(await scalar(owner,"select public.campus_found_report_by_number($1)",[foundNumber]),null);
    assert.equal((await query(owner,"select * from storage.objects where name=$1",[foundPhoto])).length,0);
    await query(guard,"select public.campus_confirm_deposit($1)",[foundDocument]);
    assert.equal(await scalar(finder,"select photo_path from public.campus_list_reports('found') where id=$1",[foundDocument]),null);
    assert.equal((await query(finder,"select * from storage.objects where name=$1",[documentPhoto])).length,0);
    await assert.rejects(query(other,"select public.campus_request_finder_contact($1)",[found]), /own pending/);
    await query(finder,"select public.campus_request_finder_contact($1)",[found]);
    assert.equal(await scalar(guard,"select finder_mobile from public.campus_staff_deposit_queue() where id=$1",[found]),"919123456701");
    const callback = (await query(finder,"select * from public.campus_my_found_handoffs() where id=$1",[found]))[0];
    assert.deepEqual(Object.keys(callback).sort(), ["contact_requested","id"]);
    assert.equal(callback.contact_requested,true);
    assert.equal((await query(owner,"select * from public.campus_my_found_handoffs() where id=$1",[found])).length,0);
    assert.equal((await query(admin,"select * from public.campus_staff_deposit_queue()")).length,0);
    const returnItem = async (item, linkedLost = null) => {
      await query(guard,"select public.campus_confirm_deposit($1)",[item]);
      if (item === found) {
        assert.equal(await scalar(owner,"select public.campus_found_report_by_number($1)",[foundNumber]),item);
        assert.equal(await scalar(other,"select public.campus_found_report_by_number($1)",[foundNumber]),null);
        assert.equal((await query(other,"select * from public.campus_report_numbers(array[$1::uuid])",[item])).length,0);
        assert.equal(await scalar(owner,"select photo_path from public.campus_search_reports('found','','','',null,0,25) where id=$1",[item]),foundPhoto);
        assert.equal((await query(owner,"select * from storage.objects where name=$1",[foundPhoto])).length,1);
        assert.equal((await query(other,"select * from storage.objects where name=$1",[foundPhoto])).length,0);
      }
      await assert.rejects(query(finder,"select public.campus_claim_item($1,'Self claim')",[item]), /unavailable|cannot claim/);
      const claim=linkedLost
        ? await scalar(owner,"select public.campus_claim_item_with_report($1,'Physical ownership evidence',$2)",[item,linkedLost])
        : await scalar(owner,"select public.campus_claim_item($1,'Physical ownership evidence')",[item]);
      assert.equal(await scalar(guard,"select status from public.campus_staff_claims() where id=$1",[claim]),"under_review");
      await assert.rejects(query(guard,"select public.campus_staff_claim_action($1,'handover')",[claim]), /Verify/);
      await assert.rejects(query(admin,"select public.campus_staff_claim_action($1,'verify')",[claim]), /unavailable/);
      await query(guard,"select public.campus_staff_claim_action($1,'verify')",[claim]);
      if (linkedLost) await assert.rejects(query(owner,"select public.campus_resolve_my_lost_report($1)",[linkedLost]), /active linked claim/);
      await query(guard,"select public.campus_staff_claim_action($1,'handover')",[claim]);
      await assert.rejects(query(guard,"select public.campus_staff_claim_action($1,'handover')",[claim]), /unavailable/);
    };
    await returnItem(found,lost);
    assert.equal((await query(owner,"select * from storage.objects where name=$1",[foundPhoto])).length,0);
    assert.equal(await scalar(owner,"select status from public.campus_my_reports() where id=$1",[lost]),"returned");
    assert.equal((await query(owner,"select * from public.campus_list_reports('lost') where id=$1",[lost])).length,0);
    assert.equal((await query(owner,"select * from public.campus_my_watchlist()")).length,0);
    assert.equal(Number(await scalar(finder,"select earned_points from public.campus_my_wallet()")),100);
    assert.equal((await query(owner,"select * from public.campus_my_notifications()")).filter((n)=>n.message.startsWith("Possible match")).length,1);
    assert.equal(await scalar(owner,"select status from public.campus_my_claims()"),"returned");
    const review=await scalar(owner,"select public.campus_submit_review('ID','Lost item','Library',$1,'10 AM','Missing after class','Essential item',$2,true)",[today,lost]);
    assert.equal((await query(guard,"select * from public.campus_staff_reviews()")).length,1);
    assert.equal((await query(admin,"select * from public.campus_staff_reviews()")).length,0);
    await assert.rejects(query(other,"select public.campus_set_review_status($1,'closed','Outcome')",[review]), /unavailable/);
    await assert.rejects(query(admin,"select public.campus_set_review_status($1,'closed','Outcome')",[review]), /unavailable/);
    await assert.rejects(query(guard,"select public.campus_set_review_status($1,'forwarded','REF')",[review]), /status change/);
    await query(guard,"select public.campus_set_review_status($1,'closed','University response recorded')",[review]);
    assert.equal(await scalar(owner,"select status from public.campus_my_reviews()"),"closed");
    assert.equal(await scalar(owner,"select student_update from public.campus_my_reviews()"),"University response recorded");
    const note=await scalar(owner,"select id from public.campus_my_notifications() limit 1");
    await query(owner,"select public.campus_read_notification($1)",[note]);
    assert.equal(await scalar(owner,"select read_at is not null from public.campus_my_notifications() where id=$1",[note]),true);
    const viaGuard = id(11);
    await query(guard,"select public.campus_staff_file_found($1,'Bag via Security','Bags','Hall',$2,'Sample','Sticker','Blue',null,null,false,'FINDER-1')",[viaGuard,today]);
    assert.ok((await query(finder,"select * from public.campus_my_reports()")).some((r)=>r.id===viaGuard));
    await query(finder,"select public.campus_request_finder_contact($1)",[viaGuard]);
    assert.equal(await scalar(guard,"select finder_mobile from public.campus_staff_deposit_queue() where id=$1",[viaGuard]),"919123456701");
    assert.equal((await query(other,"select * from public.campus_my_found_handoffs() where id=$1",[viaGuard])).length,0);
    await returnItem(viaGuard);
    for (let n=12;n<20;n++) { await report(finder,id(n),"found"); await returnItem(id(n)); }
    assert.equal(Number(await scalar(finder,"select available_points from public.campus_my_wallet()")),1000);
    await assert.rejects(query(finder,"select public.campus_redeem_voucher()"), /not enabled/);
    await query(admin,"select public.campus_admin_save_settings('+911234567890',true)");
    const voucher = await scalar(finder,"select public.campus_redeem_voucher()");
    assert.match(voucher,/^[0-9A-F]{16}$/);
    assert.equal(Number(await scalar(finder,"select available_points from public.campus_my_wallet()")),0);
    await assert.rejects(query(finder,"select public.campus_redeem_voucher()"), /1,000/);
    await query(guard,"select public.campus_use_voucher($1)",[voucher]);
    await assert.rejects(query(guard,"select public.campus_use_voucher($1)",[voucher]), /already used/);
    await db.exec("update public.campus_return_credits set earned_at=now()-interval '2 days'");
    await query(admin,"select public.campus_admin_add_semester('Test Semester',$1::date-3,$1::date-1,true)",[today]);
    await assert.rejects(query(admin,"select public.campus_admin_add_semester('Overlap',$1::date-2,$1::date,true)",[today]), /overlap/);
    assert.equal(Number(await scalar(admin,"select returned from public.campus_admin_stats()")),10);
    assert.equal((await query(other,"select * from public.campus_admin_stats()")).length,0);
    const rank=(await query(finder,"select * from public.campus_my_semester_recognition()"))[0];
    assert.equal(rank.badge,"Semester Top Finder");
    assert.equal(rank.certificate_ready,true);
    await query(admin,"select public.campus_admin_assign('former@example.test','security_official')");
    assert.equal(await scalar(former,"select account_role from public.campus_account_scope()"),"security_official");
    const selfRecovered=id(90), selfPhoto="lpu/"+owner+"/"+selfRecovered;
    await query(owner,"insert into storage.objects values ('campus-report-photos',$1)",[selfPhoto]);
    await report(owner,selfRecovered,"lost",selfPhoto);
    await assert.rejects(query(finder,"select public.campus_resolve_my_lost_report($1)",[selfRecovered]), /own open lost report/);
    await query(owner,"select public.campus_resolve_my_lost_report($1)",[selfRecovered]);
    assert.equal(await scalar(owner,"select status from public.campus_my_reports() where id=$1",[selfRecovered]),"returned");
    const older = id(91);
    await db.query("insert into public.campus_reports(id,created_by,campus,kind,title,category,location,incident_date,description,status,created_at) values ($1,$2,'lpu','found','Rare umbrella','Other','Library',current_date,'Sample','in_custody',now()-interval '20 days')",[older,finder]);
    await db.query("insert into public.campus_reports(id,created_by,campus,kind,title,category,location,incident_date,description,status) select gen_random_uuid(),$1,'lpu','found','Sample '||n,'Other','Hall',current_date,'Sample','in_custody' from generate_series(1,210)n",[finder]);
    assert.equal((await query(owner,"select * from public.campus_list_reports('found')")).some((row)=>row.id===older),false);
    assert.equal(await scalar(owner,"select id from public.campus_search_reports('found','umbrella','Other','Library',null,0,25)"),older);
    assert.equal((await query(other,"select * from public.campus_search_reports('found','umbrella',null,null,null,0,25)")).length,0);
    assert.equal((await query(owner,"select * from public.campus_search_reports('found','Sample',null,null,null,24,25)")).length,25);
    await db.exec(fs.readFileSync(path.resolve(__dirname,"../supabase/releases/lpu-release.sql"),"utf8"));
    assert.equal((await db.query("select report_number from public.campus_reports where id=$1",[legacyReport])).rows[0].report_number,legacyNumber);
    assert.equal(await scalar(finder,"select code from public.campus_my_vouchers()"),voucher);
    assert.equal(await scalar(guard,"select account_role from public.campus_account_scope()"),"security_official");
    console.log("PASS: SQL migrations, campus isolation, private photos, callback, handover and linked/self recovery, staff-filed callbacks, paginated search, review, notifications, watchlist, rewards, voucher/certificate rules, staff assignment, priority alerts, and data preserved after release SQL is reapplied.");
  } finally { await db.close(); }
}
run().catch((error)=>{ console.error(error.message); process.exitCode=1; });
