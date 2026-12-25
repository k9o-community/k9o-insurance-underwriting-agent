# Insurance Underwriting Agent: usage guide

This guide is for integrators and operators. Each task starts from an installed extension and ends in a result you can see. The placeholders (`<gateway-url>`, `<project-slug>`, `<application-id>`, `<record-id>`, `<pending-change-id>`) are defined in the [README](README.md#2-requirements). Every snippet reads an operator token from the `OPERATOR_TOKEN` environment variable.

Operators reach this extension only through the extension forwarder, signed in with a Console or CLI session. A personal access token is refused.

## Updating to 1.6.9

Version 1.6.8 shows the recommendation and premium before anyone approves them. Update, and treat any figure taken from a run reply as unapproved.

## Contents

0. [Create the collections](#0-create-the-collections)
1. [Run the underwriting for an application](#1-run-the-underwriting-for-an-application)
2. [Approve the proposal and read the result back](#2-approve-the-proposal-and-read-the-result-back)
3. [Run an application again](#3-run-an-application-again)
4. [List applications](#4-list-applications)
5. [Change what the model is told](#5-change-what-the-model-is-told)
6. [Erase an application's records](#6-erase-an-applications-records)
7. [Record policy terms and turn on the weekly concentration check](#7-record-policy-terms-and-turn-on-the-weekly-concentration-check)

A concept used in every task: a run is a proposal. The extension never stores a record itself. It asks the gateway to queue the decision record, answers `status: "queued"`, and the record exists for reads only after an admin approves it in the platform approval queue. Every recommendation is a proposal, `quote` included.

## 0. Create the collections

**Goal.** Have the collection the agent stores its records in before the first call.

An operator creates collections; the extension does not. The agent uses three collections:

- `underwriting_decisions`: the approved decision records. Runs propose into it, the read routes read it, and the erase route deletes from it.
- `policy_terms`: the policy terms you record with `POST /policies`. Only that route writes it. Needed only if you use the policy-term route or the weekly check.
- `portfolio_reviews`: the approved concentration alerts. The weekly check proposes into it. Needed only for the weekly check.

Create it in the Console (Data > Collections) before the first run. Until it exists, every route that reaches it answers `409` with code `COLLECTION_MISSING` and the name of the collection in `collection`. Create the collection, then send the request again.

## 1. Run the underwriting for an application

**Goal.** Get a recommendation and a narrative for one application, queued for approval.

**Before you start.** The extension is installed. You have an operator token with PROJECT_EDITOR or higher.

**Steps.**

1. Optional: call [`POST /applications`](api-reference.md#post-applications). It checks the application against the limits in the [README](README.md#6-limits) and returns a new `application_id` at stage `application_received`. It stores nothing. You can skip it and use an id of your own, 1 to 128 characters.
2. Call [`POST /applications/<application-id>/run`](api-reference.md#post-applicationsapplication-idrun) with that `<application-id>`. The body carries the whole application: `line` (`pc`, `life`, `health` or `commercial`, required), `applicant_name` (required), and optionally `state_code`, `coverage_amount`, `risk_factors` and `supporting_data`. Supporting data (credit score, claims history, property records, motor vehicle record points, medical records) comes only from this object. The agent fetches none of it and infers none of it.
3. Copy `pending_change_id` from the response.

**Check.** The response holds `application_id`, `status` (`queued`) and `pending_change_id`, and none of the result: it is read after approval (task 2). The premium estimate there is a monthly range in cents, labelled `estimate for underwriter review, not a rated premium`: the underwriter sets the premium, and the agent never binds, collects or issues.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR`: the message names the field, for example `line must be one of pc, life, health, commercial` or `state_code must be a two-letter upper-case state code`. Fix that field.
- `412` `INSURANCE_UNDERWRITING_AGENT_LINE_NOT_CONFIGURED` or `INSURANCE_UNDERWRITING_AGENT_JURISDICTION_NOT_CONFIGURED`: the line or state is not enabled in the install settings (`enabled_lines_of_business`, `enabled_jurisdictions`), or the application names no state while only some states are enabled. Nothing was sent to the model. An admin enables it, or use an enabled one.
- `503` `INSURANCE_UNDERWRITING_AGENT_SETTINGS_UNAVAILABLE`: the install settings could not be read, or one is not valid. Nothing was sent to the model. Send again; if it repeats, an admin corrects the setting.
- `409` `INSURANCE_UNDERWRITING_AGENT_MODEL_NOT_ALLOWED`: the default model is not on the allowed models. An admin corrects `default_inference_model` or `inference_models_allowlist`.
- `502` `INSURANCE_UNDERWRITING_AGENT_INFERENCE_FAILED`: the model call failed and nothing was proposed. Run again.
- `502` `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED`: the proposal was not queued. Check Approvals for a pending change before you run again.
- `422` `INSURANCE_UNDERWRITING_AGENT_MODEL_OUTPUT_INVALID`: a model answer did not pass validation and nothing was proposed. Run again.
- An application with much supporting data is read in parts, one model call each, so a run can take long ([parts and model calls](#long-applications-parts-and-model-calls)). A run which times out proposes nothing.

**Next.** [Approve the proposal](#2-approve-the-proposal-and-read-the-result-back).

### Long applications: parts and model calls

The model reads 2,048 tokens for the prompt and the reply together. A run keeps 448 for the reply and at most 1,552 for the prompt, counting one token for each byte of UTF-8 text. An application whose prompt fits makes one model call. A longer one is split into parts and makes one model call for each part:

- Each supporting-data entry and declared factor goes into a part; one too long for a part is split across parts with a 48-token overlap. Every part repeats the instructions, the single-value items, the items not provided and the newest prior decision id.
- There is no limit on the number of parts other than the limits on the request. At the largest application the run route accepts (three supporting-data lists of 50 entries of 500 characters, and 50 declared factors with 500-character notes), a run makes about 450 model calls with single-byte text and about 1,300 with three-byte characters when the application id is a UUID, and about 650 and 2,100 with a 128-character ASCII id. The id is repeated in every part, so a long id with non-ASCII characters leaves little room: up to about 3,100 and 9,000 calls, and some such requests are refused with `502` `INSURANCE_UNDERWRITING_AGENT_INFERENCE_FAILED` before any model call.
- **Practical size.** To stay at 50 calls or fewer with a UUID application id, send at most about 8,000 characters of supporting data with single-byte text (about 3,000 with three-byte characters). More is accepted, but the run may time out, and then nothing is proposed.
- A part that fails or gives an answer that does not pass validation fails the whole run, and nothing is proposed.
- With `audit_inference_execution_enabled` on, each model call emits its own audit event.

The parts are combined into one proposal: the most adverse recommendation, the highest score, the higher premium at each end, and everything any part named. No single call saw all the data, so a risk that only adds up across parts may be understated. The first risk flag of the proposal says so, with the number of parts.

## 2. Approve the proposal and read the result back

**Goal.** Turn the proposal into a record you can read.

**Before you start.** Task 1 done. An admin who can approve in the platform approval queue is available.

**Steps.**

1. Before approval, run `snippets/illustrative/read-an-application.ts` (curl twin: `snippets/illustrative/read-an-application.sh`) with your `<application-id>`. Both reads answer 404.

   `snippets/illustrative/read-an-application.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   const application_id = "<application-id>";

   for (const path of [`/applications/${encodeURIComponent(application_id)}`, `/recommendations/${encodeURIComponent(application_id)}`]) {
     const res = await fetch(`${base}${path}`, { headers });
     const body = await res.json();
     if (res.status === 404) {
       // INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND: nothing is approved yet for this id.
       console.log(`${path}: not approved yet`);
       continue;
     }
     if (!res.ok) throw new Error(`${res.status} ${body.code}: ${body.error}`);
     console.log(JSON.stringify(body, null, 2));
   }
   ```
2. An admin opens the platform approval queue in the Console, finds the change with your `<pending-change-id>`, checks the recommendation, the risk flags and the narrative, and approves it. A risk flag beginning `Assessed in` means the application was read in parts and its risk may be understated: check the whole application before you approve.
3. Run `snippets/illustrative/read-an-application.ts` again. The record route returns the stage and the factors with a severity derived from the stored score (below 0.4 `low`, below 0.7 `medium`, otherwise `high`). The recommendation route returns the recommendation, the narrative as `rationale`, the composite score, the conditions and the risk flags. The fields are listed in the [reference](api-reference.md#get-applicationsapplication-id).

**Check.** Both routes answer 200. `created_at` is the time the decision was proposed. Both carry `premium_estimate` and `supporting_data_absent`. The conditions, risk flags and composite score are on the recommendation route.

**When it goes wrong.**

- `404` `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND` before approval, or with a wrong id. The message is the same in both cases.
- `502` `INSURANCE_UNDERWRITING_AGENT_READ_FAILED`: the read failed. Send it again.

**Next.** [Run an application again](#3-run-an-application-again).

## 3. Run an application again

**Goal.** Add a new decision for an application that already has an approved one, for example after the facts changed.

**Before you start.** Task 2 done for this `<application-id>`.

**Steps.**

1. Run `snippets/illustrative/run-underwriting.ts` again with the same `<application-id>` and the changed application. The extension reads the application's approved records and shows the model the ids of up to five of them. The narrative has to cite at least one.

   `snippets/illustrative/run-underwriting.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   const application_id = "<application-id>";
   const application = {
     line: "pc",
     applicant_name: "Jane Roe",
     state_code: "CA",
     coverage_amount: 250000,
     risk_factors: [{ name: "Prior claim", severity: "medium", notes: "One water-damage claim in 2023" }],
     // Supporting data comes only here. Leave an item out and the reply names it as absent.
     supporting_data: { credit_score: 712, claims_history: ["One water-damage claim in 2023"] },
   };

   const res = await fetch(`${base}/applications/${encodeURIComponent(application_id)}/run`, {
     method: "POST",
     headers,
     body: JSON.stringify(application),
   });
   const body = await res.json();

   if (res.status === 422) {
     // INSURANCE_UNDERWRITING_AGENT_AGENT_PROVENANCE_VIOLATION: the narrative cited no prior decision. Nothing was proposed; run again.
     throw new Error(`${body.code}: ${body.error}`);
   }
   if (!res.ok) {
     // 400 K9O_VALIDATION_ERROR; 502 INFERENCE_FAILED, WRITE_FAILED or READ_FAILED. Nothing was proposed.
     throw new Error(`${res.status} ${body.code}: ${body.error}`);
   }

   // body.status is always "queued": an admin approves body.pending_change_id in the platform approval queue.
   // body.supporting_data.absent names what the request did not carry; body.premium_estimate is a range labelled
   // "estimate for underwriter review, not a rated premium". The underwriter sets the premium.
   console.log(JSON.stringify(body, null, 2));
   ```
2. If the answer is `422`, the narrative cited none of those ids and nothing was proposed. Run again.
3. When it answers 200, an admin approves the new `<pending-change-id>` in the platform approval queue.

**Check.** After approval, the recommendation route returns the newest approved record's recommendation. The older record stays until you erase the application.

**When it goes wrong.**

- Repeated `422`: the model keeps leaving the id out of the narrative. Nothing is stored for a failed run, so running again is safe.
- The reads still show the old decision: the new proposal is not approved. Approve it and read again.

**Next.** [List applications](#4-list-applications).

## 4. List applications

**Goal.** See every application that has an approved record, one entry each.

**Before you start.** At least one approved record. An operator token with PROJECT_VIEWER or higher.

**Steps.**

1. Run `snippets/illustrative/list-applications.ts` (curl twin: `snippets/illustrative/list-applications.sh`). It reads 50 applications at a time, newest first, and follows `next_cursor` until it is absent. Each entry is the application's newest approved record in the shape of the record route.

   `snippets/illustrative/list-applications.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   // Optional filters: limit (1 to 500, default 50), stage, cursor (the next_cursor of the previous page).
   let cursor: string | undefined;
   do {
     const query = new URLSearchParams({ limit: "50" });
     if (cursor !== undefined) query.set("cursor", cursor);

     const res = await fetch(`${base}/applications?${query}`, { headers });
     const body = await res.json();
     if (!res.ok) throw new Error(`${res.status} ${body.code}: ${body.error}`);

     for (const item of body.items) console.log(item.application_id, item.line, item.current_stage);
     cursor = body.next_cursor;
   } while (cursor !== undefined);
   ```
2. Set `limit` (1 to 500) to change the page size. Each page holds up to `limit` entries.
3. Pass `next_cursor` back as `cursor` to read the next page. The cursor is an offset; use a value a previous call returned.
4. To see which stage follows a stage, run `snippets/illustrative/next-stage.ts` (curl twin: `snippets/illustrative/next-stage.sh`). It answers `from` and `next_stages`.

   `snippets/illustrative/next-stage.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   const stage = "application_received";

   const res = await fetch(`${base}/stages/${encodeURIComponent(stage)}/transitions`, { headers });
   const body = await res.json();
   if (!res.ok) throw new Error(`${res.status} ${body.code}: ${body.error}`);

   console.log(JSON.stringify(body, null, 2));
   ```

**Check.** An application you approved is listed once, however many records it has. An application with only a pending proposal is not listed.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR` with `limit must be an integer from 1 to 500`, `cursor must be a value returned by a previous call` or `stage must be one of ...`: fix that parameter.
- The list is shorter than expected: one call reads 1000 records. With more approved records than that, the list can be incomplete. Erase records you no longer need.
- A `stage` filter returns nothing: stored records are at `decision_proposed`, so filter on that stage.

**Next.** [Change what the model is told](#5-change-what-the-model-is-told).

## 5. Change what the model is told

**Goal.** Change the facts the model weighs for an application.

**Before you start.** Task 1 done. The model's instructions are fixed. What you control is the request body of each run.

**Steps.**

1. Edit the body of `snippets/illustrative/run-underwriting.ts`:

   `snippets/illustrative/run-underwriting.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   const application_id = "<application-id>";
   const application = {
     line: "pc",
     applicant_name: "Jane Roe",
     state_code: "CA",
     coverage_amount: 250000,
     risk_factors: [{ name: "Prior claim", severity: "medium", notes: "One water-damage claim in 2023" }],
     // Supporting data comes only here. Leave an item out and the reply names it as absent.
     supporting_data: { credit_score: 712, claims_history: ["One water-damage claim in 2023"] },
   };

   const res = await fetch(`${base}/applications/${encodeURIComponent(application_id)}/run`, {
     method: "POST",
     headers,
     body: JSON.stringify(application),
   });
   const body = await res.json();

   if (res.status === 422) {
     // INSURANCE_UNDERWRITING_AGENT_AGENT_PROVENANCE_VIOLATION: the narrative cited no prior decision. Nothing was proposed; run again.
     throw new Error(`${body.code}: ${body.error}`);
   }
   if (!res.ok) {
     // 400 K9O_VALIDATION_ERROR; 502 INFERENCE_FAILED, WRITE_FAILED or READ_FAILED. Nothing was proposed.
     throw new Error(`${res.status} ${body.code}: ${body.error}`);
   }

   // body.status is always "queued": an admin approves body.pending_change_id in the platform approval queue.
   // body.supporting_data.absent names what the request did not carry; body.premium_estimate is a range labelled
   // "estimate for underwriter review, not a rated premium". The underwriter sets the premium.
   console.log(JSON.stringify(body, null, 2));
   ```
   - `risk_factors`: up to 50 entries of `name`, `severity` (`low`, `medium`, `high`) and an optional `notes` of up to 500 characters. The model reads each one.
   - `coverage_amount`: the requested coverage, 0 or more.
   - `supporting_data`: `credit_score` (300 to 900), `mvr_points` (an integer from 0 to 100), and `claims_history`, `property_records` and `medical_flags` (up to 50 strings each, up to 500 characters per string). The model reads what you send and is told which items are not provided. The values are not stored; the record keeps only the names of the items that were and were not provided.
   - `state_code`: two upper-case letters. `CA`, `MA`, `NY`, `NJ`, `HI` and `MD` add a regulatory note to the prompt; any other value, or none, adds the standard guideline sentence.
   - `line`: `pc`, `life`, `health` or `commercial`.
2. Run it with the same `<application-id>`, then approve the new proposal as in task 2.

**Check.** The recommendation route returns a rationale that reflects the change. `applicant_name` does not reach the model, so changing it changes nothing.

**When it goes wrong.**

- You expect a credit score, claims history or medical record to be used and the reply lists it under `supporting_data.absent`: the request did not carry it. The extension fetches nothing, so send it in `supporting_data` on the run.
- The model ignores a factor: only the factors in the body reach it. Check `risk_factors` is an array and that each `severity` is one of the three values.

**Next.** [Erase an application's records](#6-erase-an-applications-records).

## 6. Erase an application's records

**Goal.** Remove every approved record and every policy term of one application.

**Before you start.** An operator token with PROJECT_ADMIN. A proposal still waiting for approval is not a record and is not removed; it lands if it is approved later, so decide it in Approvals first.

**Steps.**

1. Run `snippets/illustrative/erase-an-application.ts` (curl twin: `snippets/illustrative/erase-an-application.sh`) with `<application-id>`.

   `snippets/illustrative/erase-an-application.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
   const gatewayUrl = "<gateway-url>";
   const projectSlug = "<project-slug>";
   const token = process.env.OPERATOR_TOKEN;
   if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

   const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
   const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

   const application_id = "<application-id>";

   const res = await fetch(`${base}/applications/${encodeURIComponent(application_id)}/records`, { method: "DELETE", headers });
   const body = await res.json();

   if (res.status === 409) {
     // INSURANCE_UNDERWRITING_AGENT_ERASE_QUEUED: an approval policy queued a deletion. The erasure is NOT complete.
     // Approve the queued change (or lift the policy), then run this file again.
     throw new Error(body.error);
   }
   if (!res.ok) {
     // K9O_VALIDATION_ERROR (400) or INSURANCE_UNDERWRITING_AGENT_ERASE_FAILED (502): run this file again to continue.
     throw new Error(`${res.status} ${body.code}: ${body.error}`);
   }

   console.log(`Removed ${body.deleted} approved record(s) and ${body.deleted_terms} policy term(s) of ${body.application_id}.`);
   ```
2. Read the counts: `deleted` is the number of approved records removed and `deleted_terms` the number of policy terms removed.

3. When the platform erases a subject, it calls `POST /erasure/subject` itself. The agent keeps no email or platform user id, so that call deletes nothing and its outcome is `deleted: 0` and a `not_found` count of the rows the platform counted (at least 1). Use the route above to erase the records of the application the subject applied under.

**Check.** `GET /applications/<application-id>` answers `404` `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND`. Running the erase again answers 200 with `"deleted": 0` and `"deleted_terms": 0`.

**When it goes wrong.**

- `409` `INSURANCE_UNDERWRITING_AGENT_ERASE_QUEUED`: a project approval policy queued a deletion. Nothing was removed by that call and the erasure is not complete; there is no `deleted` count.

Approve the queued change, or lift the policy, then run the snippet again. Records removed before the queued one stay removed.

- `502` `INSURANCE_UNDERWRITING_AGENT_ERASE_FAILED`: the removal stopped part-way. Run the snippet again to continue.

**Next.** [Record policy terms](#7-record-policy-terms-and-turn-on-the-weekly-concentration-check), [run the underwriting](#1-run-the-underwriting-for-an-application) for a new application, or return to the [API reference](api-reference.md).

## 7. Record policy terms and turn on the weekly concentration check

**Goal.** Keep the policy terms of the applications you underwrote, and have the agent propose an alert when one line and state holds a large share of your active policies.

**Before you start.** An operator token with PROJECT_EDITOR. The collections `policy_terms` and `portfolio_reviews` exist (section 0). Each application you record a term for has an approved underwriting record. An admin who can change install settings with a fresh step-up, and an admin who approves proposals.

**Steps.**

1. Run `snippets/illustrative/record-a-policy-term.ts` (curl twin: `snippets/illustrative/record-a-policy-term.sh`) with `<policy-id>` and `<application-id>` for each policy.

   `snippets/illustrative/record-a-policy-term.ts`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```ts
const gatewayUrl = "<gateway-url>";
const projectSlug = "<project-slug>";
const token = process.env.OPERATOR_TOKEN;
if (token === undefined) throw new Error("Set OPERATOR_TOKEN to an operator token for the project.");

const base = `${gatewayUrl}/@${projectSlug}/extensions/insurance-underwriting-agent/api`;
const headers = { authorization: `Bearer ${token}`, "content-type": "application/json" };

// One policy term. The application must already have an approved underwriting record.
const term = {
  policy_id: "<policy-id>",
  application_id: "<application-id>",
  line: "pc",
  state_code: "CA",
  effective_at: "2026-07-01T00:00:00Z",
  term_end_at: "2027-06-30T00:00:00Z",
  status: "active",
};

const res = await fetch(`${base}/policies`, { method: "POST", headers, body: JSON.stringify(term) });
const body = await res.json();

if (res.status === 422) throw new Error(`${body.code}: the application has no approved underwriting record yet.`);
if (res.status === 429) throw new Error(`${body.code}: the install holds 500 policy terms.`);
if (!res.ok) throw new Error(`${res.status} ${body.code}: ${body.error}`);

console.log(`${body.created ? "Recorded" : "Replaced"} term ${body.term_id}.`);
   ```
2. Read the reply: `created` is `true` for a new term and `false` when you sent the same policy and term end again, which replaces that term. Send `status` `ended` to take a policy out of the count. A renewal has a new `term_end_at` and is a new term.
3. An admin turns on `scheduled_portfolio_check_enabled` in the install settings and, if the default of 25 percent does not suit, sets `portfolio_concentration_pct` (1 to 100). Both changes need a fresh step-up.
4. The platform's scheduler calls the check once a week, on Monday at 07:00 UTC. For each line and state with at least 20 active policies and a share at or over the threshold it queues one proposal in `portfolio_reviews`, with the line, the state, the count, the total and the share.
5. An admin approves or rejects each proposal in the platform approval queue. The check changes no policy and rebalances nothing; the alert is for an underwriter to act on.

**Check.** The proposal appears in Approvals with the id `sched-<ISO week>-conc-<line>-<state>`. While the setting is off, the scheduler's call answers `{ "skipped": "disabled" }` and proposes nothing.

**When it goes wrong.**

- `422` `INSURANCE_UNDERWRITING_AGENT_NO_APPROVED_DECISION`: the application has no approved record yet. Approve its decision, then record the term.
- `429` `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_LIMIT`: the install holds 500 policy terms. A term set to `ended` stays stored and counts toward the 500; erasing an application's records with the erase route removes its terms.
- No proposal appears: a line and state needs at least 20 active policies and a share at or over the threshold; a policy counts once, by its newest term, and only while that term is `active` and ends in the future. If the store holds more than the check can read in one run (5 pages of 200), it proposes nothing that week.
- The same alert is proposed twice in one week: the first proposal was still waiting for approval when the check ran again. Both carry the same id.

**Next.** Return to the [API reference](api-reference.md#post-schedulesportfolio-check).
