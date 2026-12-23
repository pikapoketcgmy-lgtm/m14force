# M14 Force guard time clock: handoff notes

Company: M14 Force Sdn Bhd (Malaysia). The owner wants an installable web app (PWA)
where guards clock in/out, clients see only their own jobs, and the company sees
everything and calculates pay. Sign-in is phone number + password. UI is Chinese + English.

## What is in this folder
- `web/` : the finished front end (index.html, manifest, service worker, icons). NOT yet tested against a real backend.
  `index.html` contains two placeholders to fill in: `__SUPABASE_URL__` and `__SUPABASE_KEY__` (the publishable/anon key, never a secret key).
- `backend/schema.sql` : tables, row-level security, and the functions `clock_in`, `clock_out`, `my_client_shifts`. Apply as one migration.
- `backend/accounts.ts` : Supabase Edge Function named `accounts` (deploy with verify_jwt = false; it does its own auth).
  Actions: status, bootstrap (first admin, only while no admin exists), create, password, delete.
- `claude-artifact-version.html` : the current working version published as a Claude artifact (uses the artifact db, not Supabase). Reference for behaviour.

## Pay rules agreed with the owner
- Guards are full-time: fixed monthly salary per guard.
- Overtime: RM20/hour by default, on a day's total hours above the standard daily hours (default 8, editable per guard).
- Outstation (出坡): RM200 per day, no overtime that day.
- Rest-day work: every hour that day is paid at double the overtime rate.
- If a day is both outstation and rest day, it is treated as outstation.
- Clients are billed hours x the job's hourly rate.
- Open points the owner has not confirmed: whether the standard day is 8 or 12 hours; whether outstation is per day or per trip;
  whether rest-day double pay starts from the first hour.

## What still has to be done
1. Supabase: the owner created a new Pro organization and a project named `m14force` (Singapore). Find it with the Supabase tools.
   Apply `backend/schema.sql`, deploy `backend/accounts.ts` as function `accounts`, run the security advisor.
2. Put the project URL and publishable key into `web/index.html`.
3. Unverified assumption: sign-in maps a phone number to the email `<digits>@m14force.app` and uses email+password auth.
   If Supabase rejects that address format, switch to another scheme and update both `accounts.ts` and `index.html` (function `mail`).
4. Test for real: first-time admin setup, create a guard and a client, clock in/out, payroll numbers, and that a client cannot read other clients' data.
5. Hosting: the owner still needs to create an empty public GitHub repository `m14force` under `pikapoketcgmy-lgtm`; then publish `web/` with GitHub Pages.
   Do not use the existing `caocao.car.team` repository; it belongs to a different project.
6. Never ask the owner for the database password or a secret/service-role key.

## Update (7 Dec 2026)
- Supabase project: ref `ufxpywbhtrxscfagvzdy`, URL `https://ufxpywbhtrxscfagvzdy.supabase.co` (new Pro organization). Schema applied as migration `m14force_init`, Edge Function `accounts` deployed (verify_jwt off), URL and publishable key filled into `index.html`. Access rules and payroll maths tested; the phone-to-email sign-in is confirmed only once the first admin account is created on the live site.
- The site is published with GitHub Pages from the `gh-pages` branch: https://pikapoketcgmy-lgtm.github.io/m14force/
  Push changes to both `main` and `gh-pages`. Until the URL and publishable key are filled into `index.html`, the page shows a not-configured notice.
- When `index.html` changes, bump `CACHE` in `sw.js` so installed phones pick up the new version.
- Billing changed (owner's instruction): jobs are billed a fixed monthly fee per assigned guard by default, hourly as an option per job
  (`job_rates.bill_mode`, `monthly_fee`; function `my_client_jobs`; migration `job_monthly_fee_billing`). Monthly-fee jobs bill fee x days attended / calendar days in the month, per guard, from completed shifts (owner chose calendar days).
- Removing a guard who has shifts keeps them as inactive (`profiles.active`, sign-in banned) so past months still bill and pay; their salary for that month is pro-rated the same way. This salary rule was assumed, not confirmed by the owner. Migration `attendance_billing_and_inactive_guards`.
- Lump-sum billing type added (`bill_mode = lump`, amount in `monthly_fee`): the full amount is billed in each month that has attendance on the job. Whether a lump sum should bill once only was not confirmed by the owner. Migration `lump_sum_billing`.
- Photo required to clock in and out (owner's instruction): live camera photo, uploaded to private bucket `shift-photos` under `<guard id>/`, path stored in `shifts.photo_in` / `photo_out`; only the company can view. Migration `shift_photos`. Storage rules tested on the live database; the camera flow has NOT been tested on a real phone yet.
- Profile pictures (owner's instruction): set by the company in the person dialog, private bucket `profile-photos` under `<person id>/`, path in `profiles.photo`; shown in the people list, on-duty list, the shift photo viewer and to the person themselves. Clients cannot see them. Migration `profile_photos`.
- Outstation remark (owner's instruction): a guard who ticks outstation must type where; stored in `shifts.remark`, shown to the company and the guard, editable by the company. Clients do not see it. Migration `shift_outstation_remark`.
- GPS replaces the clock-in photo (owner's instruction): clock-in and clock-out record latitude, longitude and accuracy (`shifts.in_lat` etc.), required by the server; the company sees map links. The position is not compared with the job site. The photo step was removed; bucket `shift-photos` and old photo paths are kept. Migration `gps_clocking_replaces_photo`. Not yet tested on a real phone.
- Fake-GPS handling (owner asked to stop fake-GPS apps): a web app cannot detect mock locations. Added only an impossible-travel warning (`shifts.in_flag` / `out_flag`, function `gps_jump`), shown to the company as 位置可疑. Real detection needs a native Android app (mock-location flag) or a second proof such as the photo or a site geofence; owner has not chosen yet. Migration `gps_impossible_travel_flag`.
- Outstation at clock-out (owner's instruction): the clock-out card has the outstation tick box and location; `clock_out` takes `p_trip` and `p_remark`. Migration `clock_out_outstation`. The guard page no longer auto-refreshes while the guard has typed or ticked something.
- Scheduled start time (owner's instruction, interpreted): `guard_pay.start_time`, set per guard by the company; the first clock-in of a day later than it shows a 迟到 (late) tag to the company and the guard. Display only: it does not change pay. Owner has not confirmed whether it should be per job or affect pay. Migration `guard_scheduled_start_time`.
- Three languages (owner's instruction): Chinese, Malay and English for every screen, chosen from a dropdown in the header and remembered per phone (`MS` dictionary beside `EN` in `index.html`). The Malay text was written by Claude and has not been reviewed by a native speaker.
- Rest days and public holidays (owner's instruction): one tick box now covers both; such a day is paid on hours only, all hours at double the overtime rate, and it no longer gets the outstation allowance even if outstation is also ticked (previously outstation won). "Double price" was taken to mean double the guard's overtime hourly rate; owner has not confirmed.
- Rest day and public holiday are now separate (owner's correction, replaces the note above): `shifts.rest` = hours only at the normal hourly rate, `shifts.holiday` = hours only at double; the hourly rate is the guard's overtime rate (`guard_pay.ot_rate`), which the owner has not confirmed. Neither day gets separate overtime or the outstation allowance; holiday wins if both are ticked. Migration `shift_public_holiday`.
- Standby (owner's instruction, interpreted): `shifts.standby`, a tick box at clock-in, clock-out and in the company's edit dialog, shown as a 待命 tag. It is a label only and does not change pay or billing; owner has not said whether standby should be paid differently. Migration `shift_standby`.
- Standby clarified by owner: it means the guard is on standby and not going out with the boss. Label now says so in all three languages, and standby and outstation cannot both be ticked (UI only). Still a label that does not change pay.
- Standby is now a button, not a tick box (owner's correction): the guard clock-in card has a second button 待命（没有跟老板外出） that starts a shift recorded as standby (never outstation); the clock-out card has no standby or outstation box for a standby shift. The company can still tick or untick standby in the edit dialog. Label only; pay unchanged.
- Standby button and tick-box label shortened to just 待命 / Standby (owner's instruction).
- Client bill includes guard extras (owner's choice): each client is billed the job fee plus the guard's overtime, rest-day and public holiday pay on that client's jobs; a day's extra is split across that day's jobs by hours; the outstation allowance is not passed on. Company side computed in `sums()`, client side by function `my_client_extras` (days by Asia/Kuala_Lumpur date). Migration `client_bill_includes_guard_extras`.
- One guard, one client (owner's instruction): a guard can be assigned to several jobs only if they all belong to the same client (a job with no client counts as its own client). Enforced by database triggers; the job dialog greys out guards who already belong to another client. Migration `guard_one_client_only`.
- Individual record view (owner's instruction): the company can open one guard or one client on its own (查看 in the people list, or tap a name in the payroll and by-client tables) to see that person's month: summary figures and every shift. Uses the month selected on the payroll tab. Front-end only (`personView`).
- Android app (owner asked for an app "like Cao Cao Car Team", which is a custom domain plus a small Android APK): `m14force.apk` at the site root, source in `android/`. A WebView shell (package `com.m14force.guard`, min Android 6) that also exposes `M14Native.isMock()`; the web app refuses a clock-in when it returns true. Built and signature-verified but NOT yet installed on a real phone. Signing keystore was given to the owner, not committed. No custom domain yet; when one is added, change `HOME` in `MainActivity.java` and rebuild.
- Custom domain (owner's domain, registered at Squarespace Domains, expires 2027-01-15): the site is now served at https://m14force.com (file `CNAME`; DNS A records to GitHub Pages, `www` CNAME to pikapoketcgmy-lgtm.github.io). The old github.io link redirects. The Android app was rebuilt (versionCode 2) to open https://m14force.com/. Users must sign in again on the new address.
- Job position (owner's instruction): `profiles.position`, free text set by the company in the bodyguard dialog (suggestions: Bodyguard, Driver, Team Leader, plus positions already in use); shown in the people list, the individual view and on the guard's own screen. Label only; it does not affect pay. Migration `profile_job_position`.
- All test bodyguards, clients, jobs, shifts and photos were deleted on 2026-12-08 at the owner's request; only the admin account remains.
- One customer, one profile (owner's instruction): jobs are no longer shown to the company. A client's profile dialog holds their bodyguards (tick list) and how they are billed; behind the scenes each client has exactly one row in `jobs` (named after the client, unique per client), with `job_rates` and `job_guards` as before. The separate job dialog and job list were removed. A guard with one client no longer chooses anything before clocking in. Migration `one_profile_per_client`.
- Daily hours table (owner's instruction): the individual view of a client shows a table of hours per bodyguard for each day of the selected month, with totals; a bodyguard's individual view shows their own hours per day. Completed shifts only. Front-end only (`personView`).
- Client view for the company (owner's instruction): 顾客画面 on each client (list and individual page) shows the company exactly what that client sees after signing in, built from the company's own data (`previewClient`, state `S.preview`); 返回管理页面 goes back. Front-end only.
- Change own password (owner's instruction): every signed-in user (bodyguard, client, company) has a 修改我的密码 button at the bottom of their screen; it checks the current password by signing in again, then calls `auth.updateUser`. Front-end only (`pwDialog`). Tested with a stubbed sign-in, not yet against the live project. The company can still reset anyone's password from their profile.
- Payroll table by guard (owner's instruction): first column is now the client, and rows are sorted by client then bodyguard so each client's bodyguards sit together; unassigned bodyguards come last. Front-end only.
- Client screen daily hours (owner's instruction): the client screen (and the company's client view) now shows one table of hours per day for all of the client's bodyguards at once (`hoursGrid`), replacing the card where one bodyguard had to be picked from a dropdown.
- Company time-records tab (owner's instruction): the pick-one-bodyguard daily hours card was replaced by one table per client showing all of that client's bodyguards' hours per day (`hoursGrid` with the client name as title). Per-day overtime is no longer shown there; overtime totals remain in the payroll table.
- Payroll per client (owner's instruction): the payroll tab now shows one payroll table per client (its bodyguards, a total row, and a line with billable, payable and difference for that client), clients A to Z, then a table for bodyguards with no client. Replaces the single by-guard table. Front-end only.
- Sending the bill to a client (owner asked whether it can be sent directly): on a client (individual page and client view) the company has 用 WhatsApp 发账单, which opens WhatsApp to the client's phone number with a prefilled month summary (`billText`, `sendBill`; the company presses send), and in the client view 打印 / 存成 PDF, which prints the client-visible screen as a statement (print CSS). No email sending and no stored invoices or invoice numbers. Print and the WhatsApp hand-off were not tested on a real phone.
- Time records per client (owner's instruction): the company time-records tab is now one section per client (client name heading, that client's daily-hours table, then that client's individual clock-ins), clients A to Z. Replaces the single combined list. Front-end only.
- Bodyguard status for the company (owner's instruction, "online" taken to mean on duty): the payroll tab's on-duty card is now 保镖状态, with a count of how many are on duty out of all active bodyguards and a line naming those off duty; each bodyguard in the people list has a tag: on duty, standby or off duty. Based on open shifts, not on whether the app is open. Front-end only.
- Client screen redesigned (owner said it looked like an admin page; owner confirmed clients should see their bodyguards' photos and all charges): a card per bodyguard (photo, name, position, on duty / standby / off duty), two tiles (days of service, hours), one charges card with the total and a tap-to-open breakdown, the daily-hours table, and the shift list behind a button. The company's client view and printout show everything expanded. Migrations 18 and 19 (function `my_client_guards`, photo read rule) were applied and tested on 2026-12-09: a client sees only their own bodyguards' photos.
- The Supabase connector reaches one organization at a time; the owner also uses it for other projects, so check `list_projects` shows `m14project` before any database work.

## Dec 20, 2026: booking site at the root, clock-in at /staff/
- https://m14force.com/ now serves the customer booking site (source: repo pikapoketcgmy-lgtm/m14force-booking, copied here as `index.html` without the noindex tag).
- The clock-in app moved to https://m14force.com/staff/ (same origin, so guards stay signed in and the Android app's location permission still works).
- The booking page sends the Android app (user agent `M14ForceApp`) and the old installed home-screen app (standalone mode) straight to /staff/. No new APK is needed.
- The old root `sw.js` now removes itself and its cache; the clock-in app registers `staff/sw.js` (scope /staff/).

## Dec 20, 2026: leave requests (请假)
- Table `leave_requests` (kind annual/sick/emergency/unpaid/other, start/end date, half day, reason, optional MC photo in private bucket `leave-docs`, status pending/approved/rejected/cancelled). Migration `guard_leave_requests`.
- Guards apply and cancel their own pending requests (`leave_cancel`); only admin approves or rejects (`leave_decide`). RLS: guards see their own, admin sees all.
- Clock-in app: guard screen has a 请假 card; admin has a 请假 tab with the pending count. Payroll figures are unchanged by leave.

## Payslips (Dec 20, 2026)
- Table `public.payslips` (migrations guard_payslips, guard_payslips_info): one row per guard per month (`unique(guard_id, month)`), `lines` jsonb array of `{kind: earn|deduct, label, amount}`, `info` jsonb (name, position, days, hours, ot, trip_days at time of writing), `note`, `status` draft|issued, `issued_at`.
- RLS: admin reads and writes everything; a guard reads only their own rows with status `issued`.
- Admin: 结算 tab, column 工资单 on each guard row. Opens prefilled from the month's payroll (salary, OT, rest day, holiday, outstation); EPF/SOCSO/EIS lines start at 0 for the admin to fill. Save draft, issue, print / save as PDF, delete. Payroll maths unchanged.
- Guard: card 我的工资单 lists issued payslips; view and print / save as PDF.

## Monthly profit and loss, sponsorship (Dec 21, 2026)
- Admin tab 盈亏 in the clock-in app (admin only). Income excl. SST: online bookings with status confirmed/done and not is_test, by service month (start_at); bodyguard OT with ot_status paid; client bills from 结算 (sums().bill). SST shown separately. Costs: bodyguard pay (payslip total earnings where a payslip exists, else payroll amount) + `pl_expenses` rows the admin adds (migration monthly_pl_expenses, admin-only RLS).
- Job billing mode `sponsor` (migration job_sponsor_mode): client is charged nothing, OT/rest/holiday extras for that job are not billed (sums(), my_client_extras, my_client_jobs updated). `monthly_fee` on a sponsor job is the normal value for the record. P&L lists sponsored work with days, hours and normal value. Payroll unchanged.
- Booking site sponsorships (migration bk_sponsor_bookings): `bk_bookings.sponsor`; admin-only RPC `bk_admin_sponsor` creates a confirmed booking with price 0, list_price = normal value, no receipt, auto-picks a free car, Telegram notice "赞助单". `bk_ot_apply` refuses sponsored bookings. Booking admin: 新增赞助 button on 预订. Staff 盈亏 lists these under 赞助 and leaves them out of income.
- Customer service (bk_staff) can also add sponsored bookings (`bk_admin_sponsor` now checks bk_is_staff) and edit open ones with `bk_sponsor_update` (time, hours, model, bodyguard count, place, notes; re-picks a free car; Telegram "赞助单已修改"). Naming specific guards stays admin-only.
- Telegram alert language (migration bk_tg_language): `bk_notify.lang` zh|en, default zh, set by admin with `bk_admin_tg_set_lang` (dropdown 通知语言 on the booking admin Telegram tab). All alerts use it: new booking (`bk_tg_booking_text`), sponsored create/edit (`bk_tg_sponsor_text`), bodyguard OT (`bk_tg_ot_text`), group connected message.
- Overdue shift alert (migration shift_overdue_alert): pg_cron job `shift-overdue-check` every 10 min runs `shift_overdue_check()`, which sends one Telegram message (in the 通知语言 language) per shift open longer than `bk_notify.shift_alert_hours` (default 14) and stamps `shifts.overdue_alerted_at`. Clock-in admin: red 超时 tag on the 保镖状态 card, threshold editable there (`admin_set_shift_alert_hours`, 4 to 72). Pay maths unchanged.
- Dec 21: clock-in/out location now retries with normal (non high-accuracy) GPS, max age 2 min, when high-accuracy GPS times out or is unavailable (`locate`). Fake-GPS check and permission refusal unchanged. Reason: a guard on outstation reported clock-out not working; the server got no failed clock_out calls, so the block was on the phone.
- Dec 21: outstation clock-out: the 出坡 tick and location now survive the 60-second refresh and a failed GPS try; pressing 下班打卡 with an empty location shows a red message and marks the box; the clock in/out button greys out and reads 正在定位… while locating, with a 40-second cap so it can never stay stuck. sw v44.
- Dec 22: customer receipt upload now uses a signed-out client (sbPay) so a phone signed in as CS/admin can still upload; the DB trigger bk_staff_guard and all CS limits unchanged.
- Dec 23: /staff/ sign-in page has a 显示密码/隐藏密码 button and the line 忘记密码请找客服 with the CS WhatsApp numbers from bk_settings.cs_phones (zh/en/ms). sw v45.
