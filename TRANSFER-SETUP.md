# Move your account between Little Lanes (LL) and Toytown Traffic (TT): setup

Do every step in BOTH Supabase projects. LL = `degjdzoflgrfovaxlyfj`, TT = `wchdqawlpsmqnfyweetn`.
Prerequisite: supabase-setup.sql, supabase-accounts.sql, supabase-v59.sql, supabase-v60.sql and the `signin` function are already live in both.

## 1. Run the SQL (both projects)
1. Dashboard -> SQL Editor -> New query.
2. Paste all of `supabase-v61-transfer.sql`, Run. It is safe to run again.
3. The last line should list 4 rows: make_export_code, svc_apply_import, svc_friends_of_remote, svc_redeem_export.

## 2. Get each project's secret key
Project Settings -> API Keys -> the **secret** key (`sb_secret_...`) or the legacy `service_role` key. Keep it private: never put it in a file, a chat, or git.

## 3. Deploy the `import` function (both projects)
1. Edge Functions -> Deploy a new function -> Via Editor. Name it exactly `import`.
2. Paste all of `supabase-function-import.ts`, Deploy.
3. Open the function's settings and turn **Verify JWT OFF** (it checks the login itself, like `signin`).

## 4. Add the secrets (both projects, each pointing at the OTHER one)
Edge Functions -> Secrets -> Add new secret. Paste the keys yourself.

| In project | SRC_URL | SRC_SERVICE_KEY |
|---|---|---|
| LL (`degjdz...`) | `https://wchdqawlpsmqnfyweetn.supabase.co` | TT's secret key |
| TT (`wchdqa...`) | `https://degjdzoflgrfovaxlyfj.supabase.co` | LL's secret key |

Swapping them is the usual mistake. If they point at the wrong project, or are missing, the function answers "not set up" and no one can import. After changing secrets, redeploy the function once.

## 5. Publish the games
Publish the new `account.js` and the one-line `index.html` change (`window.LL_OTHER = {...}`) in both games, and bump the service worker cache version as usual.

## 6. Try it
1. In LL: Online -> Sign-in and devices -> "Move to / from Toytown Traffic" -> "Move to Toytown Traffic". A 10-character code and a 10-minute timer appear.
2. In TT (signed in, with a nickname): same section -> "Import from Little Lanes", type the code. You should see which nickname/friends came over.
3. Second use of the same code, an expired code, or a wrong code all say "That code didn't work".
4. Move a friend over too; whichever of the two imports second creates the friendship.

## What is and is not copied
Copied: nickname (only if it passes the nickname check, is free, and you did not rename in the last 24 h), avatar, colour, motto (if this game accepts it), accepted friends who have also moved over, blocks of people who have moved over.
Not copied: progress, scores, unlocks, messages, groups, devices, password, recovery code, parent email.
One account in one game links to exactly one account in the other. Deleting either account removes the link.

## Limits
Making a code: 5 per hour per account. Importing: 5 wrong codes per hour per account, 20 per IP, 15 tries per hour per account in total.
