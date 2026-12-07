# Insurance Underwriting Agent: API reference

This page is for operators and integrators. It lists every function, route, collection, setting and error the extension exposes. It has one schedule, the weekly concentration check, in section 2 and section 4. It writes no events of its own, so that section is absent.

All routes are under `<gateway-url>/@<project-slug>/extensions/insurance-underwriting-agent/api` and need an operator token (`Authorization: Bearer <operator-token>`). Placeholders are defined in the [README](README.md#8-placeholders). Errors come back as `{ "ok": false, "error": string, "code": string }`.

A failure also carries `message` (the same text as `error`) and `context` (the other fields of the failure).

## Contents

1. [Functions](#1-functions)
2. [Routes](#2-routes)
3. [Collections](#3-collections)
4. [Settings](#4-settings)
5. [Errors](#5-errors)

## 1. Functions

### `bff`

The one function that serves every route in section 2. It runs as a sandboxed function on the `bun` runtime, builds its gateway client from the token of each request, and keeps no state between requests.

| | |
|---|---|
| Called by | The gateway, when an operator calls a route in section 2 |
| Needs | The role of the route called |
| Idempotent | Per route, see section 2 |
| Limits | None set by the extension |

The schedule `portfolio-check` is declared in the manifest as cron `0 7 * * 1` (Monday 07:00 UTC) and invokes `POST /schedules/portfolio-check`.

Any method other than `GET` or `POST` on `/applications` answers `405` `K9O_VALIDATION_ERROR` with `Method not allowed.`

## 2. Routes

Types in the tables are wire types. `ISO 8601 timestamp` is a UTC string such as `2026-01-01T00:00:00Z`. The enums used below:

| Name | Values |
|---|---|
| `Line` | `pc`, `life`, `health`, `commercial` |
| `Stage` | `application_received`, `applicant_data_extracted`, `supporting_data_pulled`, `risk_factors_calculated`, `premium_calculated`, `coverage_recommendation`, `decision_proposed` |
| `Recommendation` | `decline`, `refer`, `quote`, `quote_with_conditions` |
| `Severity` | `low`, `medium`, `high` |

The stage names give the order of the pipeline. `supporting_data_pulled` and `premium_calculated` are positions in that order: the agent pulls no data from any source and rates no premium.

The application body used by the submit and run routes:

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `line` | string | yes | | One of `Line`. |
| `applicant_name` | string | yes | | 1 to 200 characters, not blank. Not stored and not sent to the model. |
| `state_code` | string | no | none | Two upper-case letters. |
| `coverage_amount` | number | no | none | 0 or more. Not stored. |
| `risk_factors` | array of object | no | empty | At most 50 entries. |
| `risk_factors[].name` | string | yes | | 1 to 100 characters. |
| `risk_factors[].severity` | string | yes | | One of `Severity`. |
| `risk_factors[].notes` | string | no | none | Up to 500 characters. Not stored. |
| `supporting_data` | object | no | none | The only source of supporting data. An item left out is absent: the reply says so and the model is told not to infer it. Values are not stored. |
| `supporting_data.credit_score` | number | no | absent | 300 to 900. |
| `supporting_data.claims_history` | array of string | no | absent | Up to 50 entries of 1 to 500 characters. An empty array means none on file and counts as provided. |
| `supporting_data.property_records` | array of string | no | absent | As `claims_history`. |
| `supporting_data.mvr_points` | integer | no | absent | Motor vehicle record points, 0 to 100. |
| `supporting_data.medical_flags` | array of string | no | absent | As `claims_history`. |

The items each line uses, and so reports as absent when the request leaves them out: `pc` credit score, claims history, property records, motor vehicle record; `life` medical records, credit score, claims history; `health` medical records, claims history; `commercial` credit score, claims history, property records. An item sent for a line that does not use it is used and listed as provided.

The `supporting_data` object in a reply:

| Field | Type | Notes |
|---|---|---|
| `provided` | array of string | The items the request carried: `credit_score`, `claims_history`, `property_records`, `mvr_points`, `medical_flags`. |
| `absent` | array of string | The items the line uses that the request did not carry. |
| `statement` | string | `Not provided in the request: <items>. The agent does not look these up and has not inferred them.`, or, when nothing is absent, that every item the line uses was provided in the request. |

The `premium_estimate` object in a reply or a stored record:

| Field | Type | Notes |
|---|---|---|
| `currency` | string | `USD`. |
| `period` | string | `month`. |
| `low_amount` | integer | Lower end of the range, in cents. |
| `high_amount` | integer | Upper end of the range, in cents; never below `low_amount`. |
| `label` | string | Always `estimate for underwriter review, not a rated premium`. The underwriter sets the premium; the agent never binds, collects or issues. |

### `POST /applications`

Validates one application and returns a new application id at stage `application_received`. Stores nothing and makes no model call.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call returns a new `application_id` |
| Limits | The field limits in the body table above |

**Input**: the application body above.

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `application_id` | string | A new id. |
| `line` | string | `Line`. |
| `applicant_name` | string | Echoed. |
| `state_code` | string | Present only when sent. |
| `coverage_amount` | number | Present only when sent. |
| `current_stage` | string | Always `application_received`. |
| `risk_factors` | array of object | `name`, `severity`, and `notes` when sent. |
| `supporting_data` | object | `provided`, `absent` and `statement`, as above. |
| `created_at` | ISO 8601 timestamp | Time of the call. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |

**Example**: `snippets/illustrative/submit-an-application.sh`, `snippets/illustrative/submit-an-application.sh`

### `POST /applications/<application-id>/run`

Runs one model call on the application in the body and proposes the result as a new decision record at stage `decision_proposed`.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every run proposes a new record. The id is yours, and no earlier submit is needed |
| Limits | Reads up to 1000 approved records of the application; shows the model up to 5 of their ids; model: the `default_inference_model` install setting (`phi-3-mini` until changed) |

**Input**: the application body above; `application-id` is 1 to 128 characters in the path. The body takes no model and changes no setting. Before it reads a record or calls the model, the route reads the install settings fresh (section 4) and refuses the run if the application's line or state is not enabled or the settings cannot be read.

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `application_id` | string | The id from the path. |
| `record_id` | string | The id of the new decision record. |
| `current_stage` | string | Always `decision_proposed`. |
| `recommendation` | string | `Recommendation`. `refer` when the model's answer could not be read. |
| `narrative` | string | The model's rationale. The raw answer when it could not be read. |
| `premium_estimate` | object or null | The labelled monthly range, as above. `null` when the model gave no usable range. |
| `supporting_data` | object | `provided`, `absent` and `statement`, as above. |
| `status` | string | Always `queued`. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |
| `audit` | string | Present, as `failed`, only when `audit_inference_execution_enabled` is on and the platform refused the audit event for the model call. The run is unchanged. |

The reply has no composite score, conditions or risk flags; they are in the stored record only.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `application_id must be a string of 1 to 128 characters`, or a body field fails its rule | Fix the field the message names. |
| `INSURANCE_UNDERWRITING_AGENT_SETTINGS_UNAVAILABLE` | 503 | The install settings could not be read, or one is not of its declared shape. Nothing was sent to the model | Send again; if it repeats, an admin corrects the setting. |
| `INSURANCE_UNDERWRITING_AGENT_LINE_NOT_CONFIGURED` | 412 | The application's line is not on `enabled_lines_of_business` | An admin enables the line, or use an enabled one. |
| `INSURANCE_UNDERWRITING_AGENT_JURISDICTION_NOT_CONFIGURED` | 412 | The application's state is not on `enabled_jurisdictions`, or it names no state while fewer than all are enabled | An admin enables the state, or name an enabled one. |
| `INSURANCE_UNDERWRITING_AGENT_MODEL_NOT_ALLOWED` | 409 | `default_inference_model` is not on `inference_models_allowlist` | An admin corrects one of the two settings. |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | `Prior decisions could not be read.` | Run again. |
| `COLLECTION_MISSING` | 409 | The collection `underwriting_decisions` does not exist; the body names it in `collection` | An operator creates it in the Console (Data > Collections), then send again. |
| `INSURANCE_UNDERWRITING_AGENT_INFERENCE_FAILED` | 502 | `The model call failed.` Nothing was proposed | Run again. |
| `INSURANCE_UNDERWRITING_AGENT_AGENT_PROVENANCE_VIOLATION` | 422 | The application has approved records and the narrative cited none of the ids shown to the model. Nothing was proposed | Run again. |
| `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED` | 502 | `The decision could not be proposed.` The proposal was not queued, or the gateway answered anything but `pending` | Check Approvals, then run again. |

**Example**: `snippets/illustrative/run-underwriting.sh`, `snippets/illustrative/run-underwriting.sh`

### `GET /applications`

Lists the applications that have an approved record, one entry each, newest first.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | Reads up to 1000 records per call |

Each entry is the application's newest approved record. Pending proposals are not listed.

**Input** (query)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `limit` | integer | no | 50 | 1 to 500. |
| `stage` | string | no | all | One of `Stage`. Stored records are at `decision_proposed`. |
| `cursor` | string | no | first page | The `next_cursor` of a previous page. An offset of up to 9 digits. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `items` | array of object | Each item has the fields of the record reply below. |
| `next_cursor` | string | Present when another page exists. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `policy_id must be 1 to 64 letters, digits, dots, underscores or hyphens`; `line must be one of pc, life, health, commercial`; `state_code must be a two-letter upper-case state code`; `effective_at must be an ISO 8601 date-time with a zone offset`; `term_end_at must be an ISO 8601 date-time with a zone offset`; `term_end_at must be after effective_at`; `status must be one of active, ended`; `<field> is not a supported field`; `limit must be an integer from 1 to 500`; `cursor must be a value returned by a previous call`; `stage must be one of <the Stage values>` | Fix the parameter. |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | `The records could not be read.` | Send again. |
| `COLLECTION_MISSING` | 409 | The collection `underwriting_decisions` does not exist; the body names it in `collection` | An operator creates it in the Console (Data > Collections), then send again. |

**Example**: `snippets/illustrative/list-applications.sh`, `snippets/illustrative/list-applications.sh`

### `GET /applications/<application-id>`

Returns the application's newest approved record.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | `application-id` 1 to 128 characters; reads up to 1000 records |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `application_id` | string | |
| `line` | string | `Line`. |
| `state_code` | string | Present only when the record has one. |
| `current_stage` | string | `decision_proposed`. |
| `risk_factors` | array of object | `name` (string) and `severity` (`Severity`, derived from the stored score: below 0.4 `low`, below 0.7 `medium`, otherwise `high`). |
| `premium_estimate` | object or null | The labelled monthly range, as above. |
| `supporting_data_absent` | array of string | The items the line uses that the request did not carry. |
| `created_at` | ISO 8601 timestamp | The time the decision was proposed. |

The reply has no applicant name, coverage amount, recommendation or conditions; read the recommendation from the route below.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `application_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND` | 404 | `No approved record has this application id. It may still be waiting for its checker.` | Check the id; approve the pending change. |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | `The record could not be read.` | Send again. |
| `COLLECTION_MISSING` | 409 | The collection `underwriting_decisions` does not exist; the body names it in `collection` | An operator creates it in the Console (Data > Collections), then send again. |

**Example**: `snippets/illustrative/read-an-application.sh`, `snippets/illustrative/read-an-application.sh`

### `GET /recommendations/<application-id>`

Returns the recommendation and rationale of the application's newest approved record.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | `application-id` 1 to 128 characters; reads up to 1000 records |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `application_id` | string | |
| `recommendation` | string | `Recommendation`. |
| `rationale` | string | The stored narrative. |
| `premium_estimate` | object or null | The labelled monthly range, as above. |
| `supporting_data_absent` | array of string | The items the line uses that the request did not carry. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `application_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND` | 404 | `No approved recommendation exists for this application id. It may still be waiting for its checker.` | Check the id; approve the pending change. |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | `The recommendation could not be read.` | Send again. |
| `COLLECTION_MISSING` | 409 | The collection `underwriting_decisions` does not exist; the body names it in `collection` | An operator creates it in the Console (Data > Collections), then send again. |

**Example**: `snippets/illustrative/read-an-application.sh`, `snippets/illustrative/read-an-application.sh`

### `GET /stages/<stage>/transitions`

Returns the stage that follows a stage, in the order of `Stage`.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes. It reads no data |
| Limits | None |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `from` | string | The stage from the path. |
| `next_stages` | array of string | One `Stage`, or an empty array from `decision_proposed`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `stage must be one of <the Stage values>` | Send a stage from the list. |

**Example**: `snippets/illustrative/next-stage.sh`, `snippets/illustrative/next-stage.sh`

### `DELETE /applications/<application-id>/records`

Removes every approved record and every policy term of one application. A proposal still waiting for approval is not a record and is not removed.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_ADMIN, in the project of the URL |
| Idempotent | yes: a repeat call removes what is left and answers `deleted: 0` when nothing is |
| Limits | Up to 5000 records per collection per call, in pages of 100 |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `application_id` | string | |
| `deleted` | integer | Approved underwriting records removed by this call. |
| `deleted_terms` | integer | Policy terms removed by this call; `0` when the `policy_terms` collection does not exist. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `application_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `INSURANCE_UNDERWRITING_AGENT_ERASE_QUEUED` | 409 | An approval policy queued a deletion; it was not applied and no `deleted` count is returned | Approve the queued change or lift the policy, then call again. |
| `INSURANCE_UNDERWRITING_AGENT_ERASE_FAILED` | 502 | The removal stopped, or more than 5000 records matched | Call again to continue. |
| `COLLECTION_MISSING` | 409 | The collection `underwriting_decisions` does not exist; the body names it in `collection` | An operator creates it in the Console (Data > Collections), then call again. |

**Example**: `snippets/illustrative/erase-an-application.sh`, `snippets/illustrative/erase-an-application.sh`

### `POST /policies`

Records one policy term. This is the only route that writes the `policy_terms` collection, by a direct write; the weekly check and every other route only read it. The route binds, issues and prices nothing: it keeps what the operator sends.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | yes: the same policy and term end replaces its document |
| Limits | A record is at most 1,024 bytes of JSON; an install holds at most 500 terms |

**Input**

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `policy_id` | string | yes | | 1 to 64 letters, digits, dots, underscores or hyphens. |
| `application_id` | string | yes | | 1 to 128 characters. The application must have an approved underwriting record. |
| `line` | string | yes | | One of `Line`. |
| `state_code` | string | yes | | Two upper-case letters. |
| `effective_at` | string | yes | | ISO 8601 date-time with a zone offset. |
| `term_end_at` | string | yes | | ISO 8601 date-time with a zone offset, after `effective_at`. |
| `status` | string | no | `active` | `active` or `ended`. |

Any other field is refused. The term's id is `term_<policy_id>_<term end date, UTC, yyyymmdd>`. Sending the same policy and term end again replaces that term, for example to set `status` to `ended`; a renewal has a new term end and is a new term. The weekly check counts a policy once, by its newest term.

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `term_id` | string | The id above. |
| `created` | boolean | `false` when an existing term was replaced. |
| `policy_id`, `application_id`, `line`, `state_code`, `effective_at`, `term_end_at`, `status` | | The term as stored. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A field is missing, outside its grammar or unknown, or `term_end_at` is not after `effective_at` | Fix the field named in `error`. |
| `INSURANCE_UNDERWRITING_AGENT_NO_APPROVED_DECISION` | 422 | The application has no approved underwriting record | Approve its decision first. |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_RECORD_TOO_LARGE` | 413 | The record is over 1,024 bytes | Send a smaller record. |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_LIMIT` | 429 | A new term would be the 501st | Remove terms you no longer need to track. |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_QUEUED` | 409 | A project approval policy queued the write; nothing is stored | Approve the queued change or lift the policy, then send again. |
| `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED` | 502 | The term could not be recorded | Send again. |
| `COLLECTION_MISSING` | 409 | `underwriting_decisions` or `policy_terms` does not exist | An operator creates it in the Console (Data > Collections). |

**Example**: `snippets/illustrative/record-a-policy-term.sh`, `snippets/illustrative/record-a-policy-term.sh`

### `POST /schedules/portfolio-check`

The weekly concentration check. The platform's scheduler calls it once a week (Monday 07:00 UTC) for the `portfolio-check` schedule with an empty body. It takes no operator token and no role; any other caller is refused with 403 before anything is read, and a request body is ignored.

It is off by default. The install setting `scheduled_portfolio_check_enabled` (boolean, default off, a change needs a fresh step-up) is read first on every run. While it is off the route does nothing and answers `{ "skipped": "disabled" }`. While the setting cannot be read it answers `{ "skipped": "settings_unavailable" }`. An unreadable setting never counts as on. The install setting `portfolio_concentration_pct` (integer, 1 to 100, default 25) is read in the same config call, only while the check is on: a missing value is 25, and a value that is present but not a whole number from 1 to 100 answers `{ "skipped": "settings_unavailable" }` with nothing read and nothing proposed.

| | |
|---|---|
| Called by | the platform's scheduler |
| Needs | No operator role; the caller must be the `portfolio-check` schedule |
| Idempotent | yes: the proposal id is fixed per week, line and state, and an id already approved is skipped |
| Limits | Pages of 200, at most 5 pages, a 20 second budget, at most 50 proposals per run |

**What a run does when on.** It reads the `policy_terms` collection. Each policy counts once, by its newest term, and only when that term is `active` and ends in the future. It works out each line and state's share of all active policies. A line and state with at least 20 active policies and a share at or over `portfolio_concentration_pct` gets one proposal in `portfolio_reviews` (Maker-Checker: an admin approves it in the approval queue). The route never writes a review directly and never approves anything. It flags and proposes nothing else: nothing is rebalanced, bound or issued. It calls no model and no outside host and sends no message.

**Proposal id.** `sched-<ISO week>-conc-<line>-<state>`, for example `sched-<year>-W<week>-conc-pc-CA`. Only this schedule proposes under these ids. A proposal still waiting for its approver is not visible to the next run, so the same alert can be proposed again in the same week until the first is approved; both carry the same id and, for the same policy terms, the same fields.

**Bounds.** If the store is not read to its end within the page cap and the time budget, a share over part of the book would be wrong, so the run proposes nothing and answers `stopped` `page_cap` or `time_budget`; the next run starts again. A run that reaches 50 proposals answers `stopped` `proposal_cap`.

**Audit.** The run tries to emit one audit event, `extensions.insurance_underwriting_agent.portfolio_check_run`, holding the schedule name, the outcome (`skipped`, `ran` or `failed`), a reason when there is one and the counts below. It holds no policy id or application id. The response carries `audit: "emitted"` or `"failed"`. A failed emit never undoes the run.

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `skipped` | string | `disabled` or `settings_unavailable`; present instead of the fields below. |
| `ran` | boolean | `true` when the check ran. |
| `terms_read` | integer | Policy-term documents read. |
| `proposals_made` | integer | Proposals queued this run. |
| `alerts_raised` | integer | Alerts raised this run; each alert is one proposal. |
| `stopped` | string or null | `null` when the run covered everything; otherwise `page_cap`, `time_budget` or `proposal_cap`. |
| `audit` | string | `emitted` or `failed`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `INSURANCE_UNDERWRITING_AGENT_CALLER_NOT_ALLOWED` | 403 | The caller is not the scheduler's `portfolio-check` schedule | No action: only the scheduler calls this route. |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | The policy terms or the approved reviews could not be read | The next run starts again. |
| `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED` | 502 | A proposal could not be queued | The next run starts again. |
| `COLLECTION_MISSING` | 409 | `policy_terms` or `portfolio_reviews` does not exist | An operator creates it in the Console. |

### `POST /erasure/subject`

The platform calls this route when a subject is erased; it is the manifest's `erasure_hook`. The agent stores the caller's own application id in its records and no email or platform user id, so it cannot match a record to the erased subject. The route deletes nothing and answers what it could not match, so the erasure receipt never shows an unexplained zero. Records keyed by an application id are erased with `DELETE /applications/<application-id>/records`.

| | |
|---|---|
| Called by | the platform's erasure step only; no operator token reaches it and it takes no minimum role |
| Idempotent | yes: it changes nothing |

**Input**

| Field | Type | Required | Notes |
|---|---|---|---|
| `deliveryId` | string | yes | 1 to 128 characters. |
| `erasureId` | string | yes | 1 to 128 characters. |
| `subjectId` | string | yes | 1 to 128 characters. Not stored and not echoed. |
| `matches` | array | yes | At most 50 entries of `kind`, `name` and `count`: each declared collection and the rows the platform counted for the subject. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `status` | string | Always `done`. |
| `outcome.deleted` | integer | Records deleted for the subject: always `0`. |
| `outcome.not_found` | integer | The rows the platform counted across the listed collections that the agent could not match to the subject; at least `1`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A field is missing, too long or not the expected type | The platform sends a valid call; no action. |

## 3. Collections

Three collections: `underwriting_decisions` (approved decisions), `policy_terms` (operator intake) and `portfolio_reviews` (approved concentration alerts).

### `underwriting_decisions`

The collection the routes write (by approved proposal), read and erase from. A run proposes one new document. No index is declared by the extension.

| Field | Type | Nullable | Default | Meaning |
|---|---|---|---|---|
| `record_id` | string | no | | The id of the record; the run reply returns it. |
| `application_id` | string | no | | The application id. |
| `insurance_line` | string | no | | `Line`. |
| `state_code` | string | no | empty string | The state code, empty when none was sent. |
| `stage` | string | no | | `decision_proposed`. |
| `risk_factors` | array of object | no | empty | `name` (string, 1 to 60 characters) and `weighted_score` (number, 0 to 1). |
| `composite_risk_score` | number | no | 0.5 when the answer is unreadable | The model's composite score. |
| `coverage_recommendation` | string | no | `refer` when the answer is unreadable | `Recommendation`. |
| `premium_estimate` | object | yes | `null` when the answer is unreadable or carries no usable range | `currency` (`USD`), `period` (`month`), `low_amount` and `high_amount` (integers in minor units, cents) and the label `estimate for underwriter review, not a rated premium`. |
| `supporting_data_provided` | array of string | no | empty | The supporting-data items the request carried. Names only; values are not stored. |
| `supporting_data_absent` | array of string | no | empty | The items the line uses that the request did not carry. |
| `conditions` | array of string | no | empty | |
| `risk_flags` | array of string | no | empty | Includes a count of dropped risk factors, a note when the answer was unreadable or gave no premium range, and the statement of absent supporting data. |
| `underwriting_narrative` | string | no | the raw answer when unreadable | |
| `requires_maker_checker_ratification` | boolean | no | | `true` for `decline`, `refer` and `quote_with_conditions`; `false` for `quote`. Every record is proposed whatever its value. |
| `updated_at` | ISO 8601 timestamp | no | | The time the decision was proposed. |

| | |
|---|---|
| Who can write | The extension, by a proposal that an admin approves in the platform approval queue; its erase route deletes. |
| Who can read | The routes, for approved records only. |
| Retention | None. A record stays until the erase route removes it. |
| Largest read | 1000 records per read. |

### `policy_terms`

One document per policy term, written only by `POST /policies`; every other route reads it, and erasure deletes from it. An operator creates the collection. No index is declared by the extension.

| Field | Type | Meaning |
|---|---|---|
| `id` | string | `term_<policy_id>_<term end yyyymmdd UTC>`. |
| `policy_id` | string | The policy. |
| `application_id` | string | The application the policy was underwritten under; the subject column. |
| `line` | string | `Line`. |
| `state_code` | string | Two upper-case letters. |
| `effective_at`, `term_end_at` | ISO 8601 timestamp | The term dates. |
| `status` | string | `active` or `ended`. |

| | |
|---|---|
| Who can write | `POST /policies` only, by a direct write. |
| Who can read | The weekly check, and `POST /policies` to see whether a term exists. |
| Retention | The extension declares none. A retention period is declared when the platform field for it exists. A term stays until the erase route removes it. |
| Largest | 500 documents per install, 1,024 bytes per record. |

### `portfolio_reviews`

The concentration alerts the weekly check proposes. Proposals only: no route writes it directly.

| Field | Type | Meaning |
|---|---|---|
| `id`, `review_id` | string | `sched-<ISO week>-conc-<line>-<state>`. |
| `kind` | string | `concentration`. |
| `period` | string | The ISO week, for example `<year>-W<week>`. |
| `line`, `state_code` | string | The line and state. |
| `count`, `total` | integer | Active policies in the line and state, and in the whole book. |
| `share_pct` | number | `count` over `total`, in percent, to two decimals. |
| `threshold_pct` | integer | The threshold the run used. |
| `action` | string | `review_concentration`. |

| | |
|---|---|
| Who can write | The extension, by a proposal that an admin approves. |
| Who can read | The weekly check, to skip an id already approved. |
| Retention | The extension declares none. A retention period is declared when the platform field for it exists. |
| Personal data | None: no application id, policy id or person. |

## 4. Settings

The extension declares no feature flag. It declares seven install settings, all protected (a change needs a fresh step-up). The first five are read fresh on every underwriting run; the last two are read by the weekly check. A request body never changes a setting. A setting that cannot be read, or whose value is not of its declared shape, refuses the run with `503` and is never read as a weaker default.

| Key | Type | Default | Range | Meaning |
|---|---|---|---|---|
| `enabled_lines_of_business` | list | all of `pc`, `life`, `health`, `commercial` | at most 4, no repeats | The lines a run may be for. Not on the list: `412`. Empty: every run is refused. |
| `enabled_jurisdictions` | list | all 56 codes: the 50 states, `DC`, `PR`, `GU`, `VI`, `AS`, `MP` | at most 56, no repeats | The states a run may be for. Not on the list: `412`. While fewer than all 56 are on, a run whose application names no state is refused too. Empty: every run is refused. |
| `inference_models_allowlist` | list | `["phi-3-mini"]` | `phi-3-mini`, `mistral-7b`; at most 2 | The models a run may call. The default model must be on it, or the run answers `409`. |
| `default_inference_model` | enum | `phi-3-mini` | `phi-3-mini` or `mistral-7b` | The one model every run uses. |
| `audit_inference_execution_enabled` | boolean | `false` | | When on, each model call tries to emit one audit event with the model, the outcome and the tokens used when reported, and no application content. The platform stores no extension audit event yet; a refused emit never changes the run and the reply carries `audit: failed`. |
| `scheduled_portfolio_check_enabled` | boolean | `false` | | Turns on the weekly concentration check. While it is off, or when it cannot be read, the check does nothing. |
| `portfolio_concentration_pct` | integer | `25` | 1 to 100 | The share of all active policies at or over which a line and state is flagged. Read only while the check is on. A value outside the range answers `skipped` `settings_unavailable`. |

The model is never taken from a request: it is the `default_inference_model` setting, `phi-3-mini` until an admin changes it.

## 5. Errors

Every error body is `{ "ok": false, "error": string, "code": string }`; `COLLECTION_MISSING` also carries `"collection": string`. A retry can succeed for the `502` and `422` codes. A `400` or `404` repeats until the request or the approval state changes.

| Code | Status | Reasons (the `error` text) | Retry can succeed |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `body must be an object`; `line must be one of pc, life, health, commercial`; `applicant_name must be a string of 1 to 200 characters`; `state_code must be a two-letter upper-case state code`; `coverage_amount must be a non-negative number`; `risk_factors must be an array of at most 50 entries`; `risk_factors[<n>] must be an object`; `risk_factors[<n>].name must be a string of 1 to 100 characters`; `risk_factors[<n>].severity must be one of low, medium, high`; `risk_factors[<n>].notes must be a string of at most 500 characters`; `supporting_data must be an object`; `supporting_data.<item> is not a supported item`; `supporting_data.credit_score must be a number from 300 to 900`; `supporting_data.mvr_points must be an integer from 0 to 100`; `supporting_data.<list> must be an array of at most 50 strings`; `supporting_data.<list> entries must be strings of 1 to 500 characters`; `application_id must be a string of 1 to 128 characters`; `limit must be an integer from 1 to 500`; `cursor must be a value returned by a previous call`; `stage must be one of <the Stage values>` | No, fix the request |
| `K9O_VALIDATION_ERROR` | 405 | `Method not allowed.` for a method other than `GET` or `POST` on `/applications` | No |
| `INSURANCE_UNDERWRITING_AGENT_RECORD_NOT_FOUND` | 404 | `No approved record has this application id. It may still be waiting for its checker.` (record); `No approved recommendation exists for this application id. It may still be waiting for its checker.` (recommendation) | After approval |
| `INSURANCE_UNDERWRITING_AGENT_INFERENCE_FAILED` | 502 | `The model call failed.` | Yes |
| `INSURANCE_UNDERWRITING_AGENT_AGENT_PROVENANCE_VIOLATION` | 422 | `The narrative did not cite a prior decision of this application; run again.` | Yes |
| `INSURANCE_UNDERWRITING_AGENT_WRITE_FAILED` | 502 | `The decision could not be proposed.` | Yes |
| `INSURANCE_UNDERWRITING_AGENT_SETTINGS_UNAVAILABLE` | 503 | `The install settings could not be read, or one of them is not valid, so nothing was sent to the model.` | Yes |
| `INSURANCE_UNDERWRITING_AGENT_LINE_NOT_CONFIGURED` | 412 | `This line of business is not enabled (install setting enabled_lines_of_business), so nothing was sent to the model.` | After an admin enables the line |
| `INSURANCE_UNDERWRITING_AGENT_JURISDICTION_NOT_CONFIGURED` | 412 | `This state is not enabled, or the application names no state while only some states are enabled (install setting enabled_jurisdictions), so nothing was sent to the model.` | After an admin enables the state |
| `INSURANCE_UNDERWRITING_AGENT_MODEL_NOT_ALLOWED` | 409 | `The default inference model is not in the allowed models (install settings default_inference_model and inference_models_allowlist), so nothing was sent to the model.` | After an admin corrects the settings |
| `INSURANCE_UNDERWRITING_AGENT_READ_FAILED` | 502 | `Prior decisions could not be read.` (run); `The record could not be read.` (record); `The records could not be read.` (list); `The recommendation could not be read.` (recommendation) | Yes |
| `INSURANCE_UNDERWRITING_AGENT_ERASE_FAILED` | 502 | `The records could not be removed; call again to continue.` | Yes |
| `INSURANCE_UNDERWRITING_AGENT_ERASE_QUEUED` | 409 | `A record deletion was queued for approval and has not been applied; the erasure is NOT complete. Approve the queued change or lift the approval policy, then call again: it is safe to run again.` | After approval or after lifting the policy |
| `INSURANCE_UNDERWRITING_AGENT_CALLER_NOT_ALLOWED` | 403 | `This route is called only by the platform's scheduler.` | No |
| `INSURANCE_UNDERWRITING_AGENT_NO_APPROVED_DECISION` | 422 | `No approved underwriting record has this application id. A policy term must tie to an approved decision.` | After the decision is approved |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_RECORD_TOO_LARGE` | 413 | `a policy term record is at most 1024 bytes` | No, send a smaller record |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_LIMIT` | 429 | `An install holds at most 500 policy terms. End or remove terms before adding more.` | After terms are removed |
| `INSURANCE_UNDERWRITING_AGENT_POLICY_TERM_QUEUED` | 409 | `The write was queued for approval by a project policy and has not been applied.` | After approval or after lifting the policy |
| `COLLECTION_MISSING` | 409 | `The collection "<name>" does not exist in this project. An operator creates it in the Console (Data > Collections) before this route can be used.` The body also carries `collection`, the name | After an operator creates the collection |
