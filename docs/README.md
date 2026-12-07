# Insurance Underwriting Agent

Insurance Underwriting Agent takes the details of an insurance application (line, state, requested coverage, the risk factors you declare and any supporting data you send), asks a platform-hosted model for a risk assessment, and proposes the result as a decision record with a recommendation of `decline`, `refer`, `quote` or `quote_with_conditions`, a written rationale, and a premium range that an admin approves in the platform approval queue. The premium range is labelled "estimate for underwriter review, not a rated premium": the underwriter sets the premium. The agent calls no outside system, integrates with no data vendor, and never binds, collects or issues. It is for operators and developers who build underwriting intake on a Kilimanjaro project.

This page is for evaluators and integrators. The [usage guide](usage-guide.md) walks the daily tasks and the [API reference](api-reference.md) lists every route, setting and error.

## Contents

1. [Quick start](#1-quick-start)
2. [What it does and does not do](#2-what-it-does-and-does-not-do)
3. [Requirements](#3-requirements)
4. [Install and configure](#4-install-and-configure)
5. [Troubleshooting](#5-troubleshooting)
6. [What it stores and where it sends data](#6-what-it-stores-and-where-it-sends-data)
7. [Limits](#7-limits)
8. [Placeholders](#8-placeholders)
9. [Where to go next](#9-where-to-go-next)

## 1. Quick start

Check these before you call a route. The first call is [`POST /applications/<application-id>/run`](api-reference.md#post-applicationsapplication-idrun). It needs `line` (`pc`, `life`, `health` or `commercial`) and `applicant_name` (1 to 200 characters) in the body, and takes `state_code`, `coverage_amount`, `risk_factors` and `supporting_data` as options. [`POST /applications`](api-reference.md#post-applications) checks the same body first and returns a new `application_id`; it stores nothing.

- The extension is installed and enabled in the project.
- You hold an operator token with PROJECT_EDITOR or higher in that project. Reads need PROJECT_VIEWER, and erasing needs PROJECT_ADMIN.
- An admin can approve changes in the platform approval queue. A run answers `queued`, and a read answers 404 until an admin approves the proposal.
- The collection `underwriting_decisions`, which the extension proposes records into and reads them from, exists in the project. The weekly check and the policy-term route use two more: `policy_terms` and `portfolio_reviews`. An operator creates them in the Console before the first use.
- You have filled the placeholders in section 8: `<gateway-url>`, `<project-slug>` and your operator token. The snippets in `snippets/illustrative/` read the token from `K9O_OPERATOR_TOKEN`, the shell snippets from `OPERATOR_TOKEN`.

After the run, read the result with [`GET /applications/<application-id>`](api-reference.md#get-applicationsapplication-id) and [`GET /recommendations/<application-id>`](api-reference.md#get-recommendationsapplication-id) once an admin has approved it. The [usage guide](usage-guide.md) walks these steps.

Set `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN` ([Placeholders](#8-placeholders)), then make the first call:

Illustrative: shows the shape of the call. Replace the placeholders for your project.

```sh
#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/insurance-underwriting-agent/api"
APPLICATION_ID="<application-id>"

curl -sS -X POST "$BASE/applications/$APPLICATION_ID/run" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d '{"line":"pc","applicant_name":"Jane Roe","state_code":"CA","coverage_amount":250000,"risk_factors":[{"name":"Prior claim","severity":"medium","notes":"One water-damage claim in 2023"}],"supporting_data":{"credit_score":712,"claims_history":["One water-damage claim in 2023"]}}'
```

Next: the [usage guide](usage-guide.md) and the [snippets](snippets/).

## 2. What it does and does not do

It does:

- Validate one application and answer a new `application_id` at stage `application_received` (`POST /applications`). Nothing is stored by this call.
- Run the underwriting on the application in the request body (`POST /applications/<application-id>/run`): one model call that returns risk factors with a 0 to 1 score, a composite risk score, a recommendation, a monthly premium range, conditions, risk flags and a narrative.
- Use supporting data only from the request: credit score, claims history, property records, motor vehicle record and medical records, in the `supporting_data` object of the body. Every item the line uses that the request does not carry is named as absent in the reply, in the stored record and in a risk flag, and the model is told not to infer it.
- Give the premium as a range in US cents per month, with the label "estimate for underwriter review, not a rated premium". The underwriter sets the premium.
- Give the model fixed regulatory notes for six states (`CA`, `MA`, `NY`, `NJ`, `HI`, `MD`) and a standard guideline sentence for every other state or none.
- Queue every result as a proposal. Nothing is stored until an admin approves it in the platform approval queue.
- When the application already has approved records, show the model the ids of up to five of them and refuse a narrative that cites none of them (`422`).
- Read approved records back: one application, a list of applications, the latest recommendation, and the next stage from a stage.
- Erase every approved record and every policy term of one application (`DELETE /applications/<application-id>/records`, PROJECT_ADMIN).
- Keep the policy terms an operator records (`POST /policies`, PROJECT_EDITOR): the policy, its application, line, state, term dates and status. The application must already have an approved record.
- Once a week, when an admin has turned it on, count the active policies by line and state and propose an alert for each line and state whose share is at or over a threshold you set (`POST /schedules/portfolio-check`, called by the platform's scheduler). It is off by default (section 4). The alert is a proposal for an underwriter to approve; nothing is rebalanced, bound or issued, and no model is called.
- Answer the platform's subject-erasure call (`POST /erasure/subject`): the agent holds only application ids, so it answers `deleted: 0` and a `not_found` count, and the records are erased by application id with the erase route.
- Show a read-only Console page at `/extensions/insurance-underwriting-agent/*`: the applications that have an approved record, newest first, and a lookup of one application with its recommendation. It reads `GET /applications`, `GET /applications/<application-id>` and `GET /recommendations/<application-id>` as the signed-in operator, so it needs PROJECT_VIEWER. It links to Approvals and the Audit log in the Console.

It does not:

- Pull supporting data. It integrates with no credit bureau, claims database, property data source, motor vehicle record service or medical records source, and it does not infer an item the request leaves out. The model is told each missing item is not provided; it works from what the request carries.
- Rate a premium. It reads no rating tables. The model estimates a monthly premium range in USD, stored and returned as integer cents with the label above.
- Bind, collect or issue. It binds no policy, collects no payment or premium, issues no policy and sends no notice to an applicant. It does not verify an applicant's identity.
- Approve its own proposals. Every run answers `queued`; there is no auto-approval for any recommendation, including `quote`.
- Store the applicant name, the coverage amount or the notes of a declared factor, and it does not send the applicant name to the model. They are returned in the submit and run replies only.
- Keep adjudicator decisions, per-line approver acknowledgements or risk-factor snapshots. It creates no SQL table.
- Take the model from the request, or any setting from the request. The lines, states and models a run may use are install settings (section 4), read fresh on every run.
- Write events of its own. Its one schedule is the weekly concentration check, which does nothing until an admin turns it on. The weekly run tries to emit one content-free audit event and carries on if it cannot.
- Fill the policy terms from a sibling extension or from a feed. The operator route is the only writer.
- Run an underwriting or record a decision from the Console page. The page only reads; a run is an API call and a proposal is decided in Approvals.

## 3. Requirements

| Need | Detail |
|---|---|
| Project | A Kilimanjaro project with the extension installed. |
| Operator token | An operator token for the project. `GET` routes need PROJECT_VIEWER, `POST` routes PROJECT_EDITOR, the erase route PROJECT_ADMIN. |
| Approver | An admin who can approve changes in the platform approval queue. |
| Model | `phi-3-mini`, which the platform hosts, until an admin changes the install settings. The manifest lists `mistral-7b` as the second compatible model; it is used only after an admin adds it to the allowed models and makes it the default model (section 4). |
| Vault, external account | None. The extension holds no credential and calls no external system. |
| To run the snippets | `curl`. |

## 4. Install and configure

Install the extension from the catalogue into the project. It declares seven install settings, all protected, so a change to any of them needs a fresh step-up. A run reads the first five fresh on every request, before it reads a record or calls the model. A setting that cannot be read, or whose value is not of its declared shape, refuses the run with `503` and nothing is sent to the model. A request body never changes a setting.

| Setting | Type | Default | Meaning |
|---|---|---|---|
| `enabled_lines_of_business` | list of `pc`, `life`, `health`, `commercial` | all four | The lines a run may be for. A run for a line that is not on the list answers `412`. An empty list refuses every run. |
| `enabled_jurisdictions` | list of two-letter codes: the 50 states, `DC`, `PR`, `GU`, `VI`, `AS`, `MP` | all 56 | The states a run may be for. A run for a state that is not on the list answers `412`. While fewer than all 56 are on, a run whose application names no state is also refused. An empty list refuses every run. |
| `inference_models_allowlist` | list of `phi-3-mini`, `mistral-7b` | `phi-3-mini` | The models a run may call. The default model must be on it, or the run answers `409`. |
| `default_inference_model` | `phi-3-mini` or `mistral-7b` | `phi-3-mini` | The one model every run uses. |
| `audit_inference_execution_enabled` | on or off | off | When on, each model call tries to emit one audit event with the model, the outcome and the tokens used when reported, and no application content. The platform stores no extension audit event yet, so the emit is refused today; the run carries on and its answer says `audit: failed`. |
| `scheduled_portfolio_check_enabled` | on or off | off | Turns on the weekly concentration check. While it is off, or when it cannot be read, the check does nothing. |
| `portfolio_concentration_pct` | whole number, 1 to 100 | 25 | A line and state is flagged when it holds at least this percentage of all active policies. A value outside the range, or not a whole number, stops the check until it is corrected. It is read only while the check is on. |

A line and state also needs at least 20 active policies to be flagged, whatever its share.

The model is the default model setting (`phi-3-mini` until it is changed) on every call. It is never read from the request body. A fresh install runs the same as before, except that a `state_code` that is not a US state, `DC` or a territory is refused with `412`.

## 5. Troubleshooting

| You see | Cause | Fix |
|---|---|---|
| `404` `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND` right after a run | The proposal is not approved yet | An admin approves `<pending-change-id>` in the platform approval queue, then read again. |
| `400` `K9O_VALIDATION_ERROR` | A field is missing or out of range. The message names the field | Fix the field named in `error` and send again. |
| `422` `INSURANCE_UNDERWRITING_AGENT_AGENT_PROVENANCE_VIOLATION` | The application has approved records and the narrative cited none of the ids shown to the model. Nothing was proposed | Run again. |
| `503` `INSURANCE_UNDERWRITING_AGENT_SETTINGS_UNAVAILABLE` | The install settings could not be read, or one is not of its declared shape. Nothing was sent to the model | Send again; if it repeats, an admin corrects the setting in the install settings. |
| `412` `INSURANCE_UNDERWRITING_AGENT_LINE_NOT_CONFIGURED` or `INSURANCE_UNDERWRITING_AGENT_JURISDICTION_NOT_CONFIGURED` | The application's line or state is not on the enabled list (or it names no state while only some states are enabled) | An admin adds it in the install settings, or use an enabled line or state. |
| `409` `INSURANCE_UNDERWRITING_AGENT_MODEL_NOT_ALLOWED` | The default model is not on the allowed models | An admin corrects `default_inference_model` or `inference_models_allowlist`. |
| `502` `INSURANCE_UNDERWRITING_AGENT_INFERENCE_FAILED` | The model call failed. Nothing was proposed | Run again. |
| `502` `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED` | The proposal was not queued, or the gateway answered anything but `pending` | Check Approvals first, then run again. |
| `409` `COLLECTION_MISSING` | The collection named in `collection` does not exist in the project | An operator creates it in the Console (Data > Collections), then send again. See the usage guide, section 0. |
| `422` `INSURANCE_UNDERWRITING_AGENT_NO_APPROVED_DECISION` | `POST /policies` for an application with no approved record | Approve the application's decision first, then record the term. |
| `429` `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_LIMIT` | The install holds 500 policy terms | Remove terms of applications you no longer need to track, then record again. |
| `409` `INSURANCE_UNDERWRITING_AGENT_ERASE_QUEUED` | An approval policy queued a deletion. The erasure is not complete | Approve the queued change or lift the policy, then call the erase route again. |
| A run answers `refer` and the narrative is raw, unformatted text | The model's answer could not be read as JSON; a risk flag says so | Run again. Do not approve the proposal. |
| The same application shows an old recommendation | The newest approved record wins; the new proposal is not approved | Approve the pending change. |

The full error list with reasons is in the [API reference](api-reference.md#5-errors).

## 6. What it stores and where it sends data

**Stored.** One collection, `underwriting_decisions`, holds approved records only. Each run proposes a new record; a repeat run adds one and changes none. A record holds:

| Field | Held |
|---|---|
| `record_id`, `application_id`, `insurance_line`, `state_code`, `stage` (`decision_proposed`), `updated_at` | Always. `state_code` is empty when you sent none. |
| `risk_factors` | The factors the model returned whose name is a short label (1 to 60 characters, starting with a letter, then letters, digits, spaces and `()-_/&.`) and whose score is 0 to 1: name and `weighted_score` only. Others are dropped and a risk flag counts them. |
| `composite_risk_score`, `coverage_recommendation`, `conditions`, `risk_flags`, `underwriting_narrative`, `requires_maker_checker_ratification` | Always. The narrative and the conditions are the model's text and can be confidential. |
| `premium_estimate` | `low_amount` and `high_amount` in integer minor units (cents) per month, `currency` (`USD`), `period` (`month`) and the `label`. `null` when the model gave no usable range. |
| `supporting_data_provided`, `supporting_data_absent` | The names of the supporting-data items the request carried and of those the line uses that it did not. Names only: the values are never stored. |

A model answer that cannot be read as JSON is stored as a `refer` record with no factors and the raw answer as the narrative.

No applicant name, coverage amount, factor note or supporting-data value is stored by the agent itself; the narrative is the model's text and can name the applicant. The application id identifies the person the record is about, but it is the caller's own id and holds no email or platform user id, so the manifest declares the records collection as an `external` subject and an erasure hook, `POST /erasure/subject`. When the platform erases a subject, the hook answers `deleted: 0` and a `not_found` count of the rows the platform counted (at least 1); it deletes nothing. Erase the records of an application with the erase route. There is no retention period: a record stays until you erase it with `DELETE /applications/<application-id>/records`.

`policy_terms` holds one document per policy term that an operator records with `POST /policies`: `policy_id`, `application_id`, `line`, `state_code`, `effective_at`, `term_end_at` and `status`. The manifest declares it as an `external` subject under `application_id`, and the erase route removes an application's terms with its records. `portfolio_reviews` holds the approved concentration alerts: a line, a state, counts and shares, with no application id, policy id or person. The extension declares no retention period for either collection; a retention period is declared when the platform field for it exists.

The install creates no SQL table; every record is a document in a collection.

**Sent.** The extension calls no outside host. The weekly check calls no model and sends no message. Each underwriting run makes one model call through the gateway to the platform-hosted model the default model setting names (`phi-3-mini` until it is changed). The prompt holds the application id, the state, the requested coverage amount, the declared risk factors with their notes, the supporting data the request carried (each missing item marked not provided), the ids of up to five prior records and the regulatory note for the state. It does not hold the applicant name.

## 7. Limits

| Limit | Value |
|---|---|
| `applicant_name` | 1 to 200 characters |
| `state_code` | Two upper-case letters |
| `coverage_amount` | A number of 0 or more |
| `risk_factors` | Up to 50 entries; `name` 1 to 100 characters, `notes` up to 500 characters |
| `supporting_data` | `credit_score` 300 to 900; `mvr_points` an integer 0 to 100; `claims_history`, `property_records` and `medical_flags` each up to 50 strings of 1 to 500 characters |
| `application_id` in a path | 1 to 128 characters |
| List page size | 1 to 500, default 50 |
| Records read by one list or one run | 1000. With more approved records than that a list can be incomplete |
| Prior records shown to the model | 5 |
| Erase | Up to 5000 records per call, deleted in pages of 100. Call again to continue |
| Policy term record | At most 1,024 bytes of JSON (`413`) |
| Policy terms per install | 500 (`429` for a new one beyond that) |
| Weekly check | Pages of 200, at most 5 pages, a 20 second budget, at most 50 proposals per run; a store not read to its end proposes nothing that week |
| Rate limit | The extension sets none |

## 8. Placeholders

Placeholders used in this folder:

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your Kilimanjaro gateway. |
| `<project-slug>` | The slug of your project. |
| `<operator-token>` | An operator token for the project, sent as `Authorization: Bearer <operator-token>`. The snippets read it from the `K9O_OPERATOR_TOKEN` environment variable and the shell snippets from `OPERATOR_TOKEN`. It is the access token from a Console sign-in or from CLI device login. A personal access token is refused. |
| `<application-id>` | The `application_id` the submit route returns, or an id you choose for a run. 1 to 128 characters. |
| `<record-id>` | The `record_id` a run returns: the id of the decision record. |
| `<pending-change-id>` | The `pending_change_id` a run returns; you find it in Approvals. |

All routes are under `<gateway-url>/@<project-slug>/extensions/insurance-underwriting-agent/api`.

The snippets read these environment variables:

| Variable | Value |
|---|---|
| `K9O_GATEWAY_URL` | The value of `<gateway-url>`. |
| `K9O_PROJECT_SLUG` | The value of `<project-slug>`. |
| `K9O_OPERATOR_TOKEN` | An operator token for the project. |

## 9. Where to go next

- [Usage guide](usage-guide.md): open, run, approve, read, change what the model is told, and erase, task by task.
- [API reference](api-reference.md): every route, collection, setting and error.
