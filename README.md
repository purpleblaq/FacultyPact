# FacultyPact

FacultyPact is a Clarity smart contract deployed on the Stacks blockchain that coordinates transparent, on-chain decision-making for academic institutions. It provides a structured governance framework for academic policy development, tenure reviews, and institutional mandate management, ensuring every vote, verdict, and endorsement is permanently recorded and publicly auditable.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Role Hierarchy](#role-hierarchy)
- [Contract Architecture](#contract-architecture)
- [Public Functions](#public-functions)
  - [Faculty Registration](#faculty-registration)
  - [Proposal Management](#proposal-management)
  - [Tenure Reviews](#tenure-reviews)
  - [Institutional Mandates](#institutional-mandates)
- [Read-Only Functions](#read-only-functions)
- [Error Reference](#error-reference)
- [Constants Reference](#constants-reference)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

FacultyPact replaces opaque administrative processes with verifiable, permissioned on-chain governance. Three independent modules handle distinct workflows:

- **Proposals** — Any registered faculty member may author a policy, curriculum, budget, or governance proposal. All registered faculty vote, and results are finalized on-chain once the deadline passes.
- **Tenure Reviews** — Department chairs and above submit tenure cases. Committee members submit verdicts with a hash-linked notes reference. Deans finalize outcomes.
- **Mandates** — Deans and Provosts issue institutional directives. Eligible faculty members endorse or object. Provosts finalize adoption.

All state changes increment a per-principal audit counter, providing a lightweight on-chain activity ledger.

---

## Features

- On-chain faculty registry with role-based access control across five hierarchical roles
- Three-track governance: policy proposals, tenure reviews, and institutional mandates
- Quorum enforcement for proposals (50% of active faculty, configurable via basis points)
- Deadline-gated voting windows tied to Stacks block height
- Plurality-based tenure outcome resolution (approve, reject, or defer)
- Endorsement/objection tallying for institutional mandates
- Self-review protection for tenure cases
- Immutable per-principal audit action counter
- Fully composable read-only query surface for front-end and indexer integration

---

## Role Hierarchy

Roles are assigned as unsigned integers and determine which governance actions a principal may perform. Higher numeric values inherit access to lower-role actions where minimum role checks are applied.

| Role Constant | Value | Description |
|---|---|---|
| `ROLE-FACULTY` | `1` | Base level; can create proposals and vote |
| `ROLE-CHAIR` | `2` | Can submit and vote on tenure reviews |
| `ROLE-DEAN` | `3` | Can issue mandates and finalize tenure reviews |
| `ROLE-PROVOST` | `4` | Can finalize mandates |
| `ROLE-ADMIN` | `5` | Can register, deactivate, and update any faculty member |

The contract deployer (`CONTRACT-OWNER`) has implicit admin privileges regardless of registry status.

---

## Contract Architecture

```
faculty-registry          — Principal -> role, department, name, active flag
proposals                 — Proposal ID -> full proposal state and vote tallies
proposal-votes            — (Proposal ID, Voter) -> vote value and block height
tenure-reviews            — Review ID -> case details and verdict tallies
tenure-review-votes       — (Review ID, Reviewer) -> verdict, notes hash, block height
mandates                  — Mandate ID -> directive details and response tallies
mandate-responses         — (Mandate ID, Responder) -> endorsed flag and block height
audit-log-count           — Principal -> cumulative action count
```

Global counters (`proposal-count`, `tenure-count`, `mandate-count`, `faculty-count`) are auto-incremented and serve as sequential IDs.

---

## Public Functions

### Faculty Registration

---

#### `register-faculty`

Registers a new principal as a faculty member. Can only be called by the contract owner or an active admin.

| Parameter | Type | Description |
|---|---|---|
| `member` | `principal` | Stacks address to register |
| `role` | `uint` | Role constant (1–5) |
| `department` | `string-ascii 64` | Department name (non-empty) |
| `name` | `string-ascii 128` | Display name (non-empty) |

Returns `(ok true)` on success. Increments `faculty-count`.

Errors: `ERR-NOT-AUTHORIZED`, `ERR-INVALID-ROLE`, `ERR-ALREADY-REGISTERED`, `ERR-INVALID-INPUT`

---

#### `deactivate-faculty`

Marks an active faculty member as inactive and decrements `faculty-count`. The principal's registry entry is retained for historical reference.

| Parameter | Type | Description |
|---|---|---|
| `member` | `principal` | Address to deactivate |

Returns `(ok true)`.

Errors: `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`

---

#### `update-faculty-role`

Changes the role of an existing active faculty member.

| Parameter | Type | Description |
|---|---|---|
| `member` | `principal` | Address whose role is being updated |
| `new-role` | `uint` | New role constant (1–5) |

Returns `(ok true)`.

Errors: `ERR-NOT-AUTHORIZED`, `ERR-INVALID-ROLE`, `ERR-NOT-REGISTERED`

---

### Proposal Management

---

#### `create-proposal`

Creates a new governance proposal open to all registered faculty. The `duration` parameter is expressed in Stacks blocks and must be at least `144` blocks (approximately 24 hours at ~10 minutes per block).

| Parameter | Type | Description |
|---|---|---|
| `title` | `string-ascii 128` | Short proposal title (non-empty) |
| `description` | `string-ascii 512` | Full proposal text (non-empty) |
| `ptype` | `uint` | Proposal type: `1` Policy, `2` Curriculum, `3` Budget, `4` Governance |
| `duration` | `uint` | Voting window length in blocks (minimum `144`) |

Returns `(ok proposal-id)` where `proposal-id` is the new sequential identifier.

Errors: `ERR-NOT-REGISTERED`, `ERR-INVALID-INPUT`

---

#### `vote-on-proposal`

Casts a vote on an open proposal. Each registered faculty member may vote exactly once. Voting is blocked after the proposal deadline or after finalization.

| Parameter | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | Target proposal identifier |
| `vote` | `uint` | `1` Yes, `2` No, `3` Abstain |

Returns `(ok true)`.

Errors: `ERR-NOT-REGISTERED`, `ERR-INVALID-INPUT`, `ERR-PROPOSAL-NOT-FOUND`, `ERR-PROPOSAL-CLOSED`, `ERR-DEADLINE-PASSED`, `ERR-ALREADY-VOTED`

---

#### `finalize-proposal`

Closes a proposal and records the outcome after its deadline has passed. Any registered faculty member may trigger finalization. A proposal passes if total votes meet quorum (50% of active faculty) and yes votes outnumber no votes.

| Parameter | Type | Description |
|---|---|---|
| `proposal-id` | `uint` | Target proposal identifier |

Returns `(ok true)` if the proposal passed, `(ok false)` if it failed or quorum was not met.

Errors: `ERR-NOT-REGISTERED`, `ERR-PROPOSAL-NOT-FOUND`, `ERR-PROPOSAL-CLOSED`, `ERR-DEADLINE-NOT-PASSED`

---

### Tenure Reviews

---

#### `submit-tenure-review`

Opens a tenure review case for a candidate. Requires at minimum a Chair role. The submitter cannot be the candidate (self-review is prohibited). Duration must be at least `288` blocks (approximately 48 hours).

| Parameter | Type | Description |
|---|---|---|
| `candidate` | `principal` | Address of the tenure candidate |
| `candidate-name` | `string-ascii 128` | Candidate's display name (non-empty) |
| `department` | `string-ascii 64` | Department name (non-empty) |
| `duration` | `uint` | Review window length in blocks (minimum `288`) |

Returns `(ok review-id)`.

Errors: `ERR-NOT-REGISTERED`, `ERR-NOT-AUTHORIZED`, `ERR-SELF-REVIEW`, `ERR-INVALID-INPUT`

---

#### `submit-tenure-verdict`

Submits a committee verdict on an open tenure review. Requires at minimum a Chair role. The candidate cannot vote on their own review. `notes-hash` is a 32-byte hash (e.g., SHA-256) of off-chain review notes, providing an immutable content reference.

| Parameter | Type | Description |
|---|---|---|
| `review-id` | `uint` | Target review identifier |
| `verdict` | `uint` | `1` Approve, `2` Reject, `3` Defer |
| `notes-hash` | `buff 32` | 32-byte hash of off-chain review notes |

Returns `(ok true)`.

Errors: `ERR-NOT-REGISTERED`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-INPUT`, `ERR-TENURE-NOT-FOUND`, `ERR-TENURE-CLOSED`, `ERR-DEADLINE-PASSED`, `ERR-SELF-REVIEW`, `ERR-ALREADY-REVIEWED`

---

#### `finalize-tenure-review`

Closes a tenure review after its deadline and records the plurality outcome. Requires at minimum a Dean role. The outcome is determined by whichever verdict (approve, reject, defer) received the most votes. Ties default to `VERDICT-DEFER`.

| Parameter | Type | Description |
|---|---|---|
| `review-id` | `uint` | Target review identifier |

Returns `(ok outcome)` where outcome is `1` (Approved), `2` (Rejected), or `3` (Deferred).

Errors: `ERR-NOT-REGISTERED`, `ERR-NOT-AUTHORIZED`, `ERR-TENURE-NOT-FOUND`, `ERR-TENURE-CLOSED`, `ERR-DEADLINE-NOT-PASSED`

---

### Institutional Mandates

---

#### `issue-mandate`

Issues a new institutional directive. Requires at minimum a Dean role. `required-role` sets the minimum role allowed to respond to the mandate. Duration must be at least `72` blocks (approximately 12 hours).

| Parameter | Type | Description |
|---|---|---|
| `title` | `string-ascii 128` | Short mandate title (non-empty) |
| `directive` | `string-ascii 512` | Full directive text (non-empty) |
| `required-role` | `uint` | Minimum role required to respond (1–5) |
| `duration` | `uint` | Response window length in blocks (minimum `72`) |

Returns `(ok mandate-id)`.

Errors: `ERR-NOT-REGISTERED`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-ROLE`, `ERR-INVALID-INPUT`

---

#### `respond-to-mandate`

Submits an endorsement or objection to an open mandate. The caller's role must meet or exceed `required-role`. Each eligible principal may respond exactly once.

| Parameter | Type | Description |
|---|---|---|
| `mandate-id` | `uint` | Target mandate identifier |
| `endorse` | `bool` | `true` to endorse, `false` to object |

Returns `(ok true)`.

Errors: `ERR-NOT-REGISTERED`, `ERR-MANDATE-NOT-FOUND`, `ERR-MANDATE-CLOSED`, `ERR-DEADLINE-PASSED`, `ERR-NOT-AUTHORIZED`, `ERR-ALREADY-ENDORSED`

---

#### `finalize-mandate`

Closes a mandate after its deadline and records whether it was adopted. Requires Provost role or the contract owner. A mandate is adopted if endorsements outnumber objections.

| Parameter | Type | Description |
|---|---|---|
| `mandate-id` | `uint` | Target mandate identifier |

Returns `(ok true)` if adopted, `(ok false)` if not.

Errors: `ERR-NOT-AUTHORIZED`, `ERR-NOT-REGISTERED`, `ERR-MANDATE-NOT-FOUND`, `ERR-MANDATE-CLOSED`, `ERR-DEADLINE-NOT-PASSED`

---

## Read-Only Functions

These functions are free to call and do not modify state.

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-faculty` | `member: principal` | `(optional {...})` | Full registry entry for a principal |
| `get-faculty-count` | — | `uint` | Number of currently active faculty members |
| `get-proposal` | `proposal-id: uint` | `(optional {...})` | Full proposal record |
| `get-proposal-count` | — | `uint` | Total proposals ever created |
| `get-proposal-vote` | `proposal-id: uint, voter: principal` | `(optional {...})` | A member's vote on a specific proposal |
| `proposal-meets-quorum` | `proposal-id: uint` | `bool` | Whether current vote total meets quorum |
| `is-proposal-open` | `proposal-id: uint` | `bool` | Whether the proposal is still accepting votes |
| `get-tenure-review` | `review-id: uint` | `(optional {...})` | Full tenure review record |
| `get-tenure-count` | — | `uint` | Total tenure reviews ever submitted |
| `get-tenure-verdict` | `review-id: uint, reviewer: principal` | `(optional {...})` | A reviewer's verdict on a specific case |
| `is-tenure-review-open` | `review-id: uint` | `bool` | Whether the review window is still open |
| `get-mandate` | `mandate-id: uint` | `(optional {...})` | Full mandate record |
| `get-mandate-count` | — | `uint` | Total mandates ever issued |
| `get-mandate-response` | `mandate-id: uint, responder: principal` | `(optional {...})` | A member's response to a specific mandate |
| `is-mandate-open` | `mandate-id: uint` | `bool` | Whether the mandate is still accepting responses |
| `get-audit-count` | `actor: principal` | `{count: uint}` | Cumulative on-chain action count for any principal |
| `get-quorum-needed` | — | `uint` | Current quorum threshold (number of votes) |
| `get-contract-owner` | — | `principal` | The deploying principal of this contract |

---

## Error Reference

| Constant | Code | Trigger Condition |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller lacks required role or is not the owner |
| `ERR-ALREADY-REGISTERED` | `u101` | Principal is already in the faculty registry |
| `ERR-NOT-REGISTERED` | `u102` | Caller is not an active faculty member |
| `ERR-PROPOSAL-NOT-FOUND` | `u103` | No proposal exists with the given ID |
| `ERR-PROPOSAL-CLOSED` | `u104` | Proposal has already been finalized |
| `ERR-PROPOSAL-ACTIVE` | `u105` | Reserved for future use |
| `ERR-ALREADY-VOTED` | `u106` | Caller has already voted on this proposal |
| `ERR-INVALID-INPUT` | `u107` | A parameter failed validation (empty string, bad type, short duration) |
| `ERR-QUORUM-NOT-MET` | `u108` | Reserved; quorum result reflected in `finalize-proposal` return value |
| `ERR-TENURE-NOT-FOUND` | `u109` | No tenure review exists with the given ID |
| `ERR-TENURE-CLOSED` | `u110` | Tenure review has already been finalized |
| `ERR-ALREADY-REVIEWED` | `u111` | Caller has already submitted a verdict on this review |
| `ERR-MANDATE-NOT-FOUND` | `u112` | No mandate exists with the given ID |
| `ERR-MANDATE-CLOSED` | `u113` | Mandate has already been finalized |
| `ERR-ALREADY-ENDORSED` | `u114` | Caller has already responded to this mandate |
| `ERR-DEADLINE-PASSED` | `u115` | The action window for this item has expired |
| `ERR-DEADLINE-NOT-PASSED` | `u116` | Finalization attempted before the deadline has elapsed |
| `ERR-SELF-REVIEW` | `u117` | Candidate attempted to submit or vote on their own tenure review |
| `ERR-INVALID-ROLE` | `u118` | Provided role value is not a recognized constant |

---

## Constants Reference

| Constant | Value | Description |
|---|---|---|
| `MIN-PROPOSAL-DURATION` | `144` blocks | ~24 hours minimum voting window |
| `MIN-TENURE-DURATION` | `288` blocks | ~48 hours minimum review window |
| `MIN-MANDATE-DURATION` | `72` blocks | ~12 hours minimum mandate window |
| `QUORUM-BASIS-POINTS` | `5000` | 50% of active faculty required for quorum |
| `BASIS-POINTS-DENOM` | `10000` | Denominator for basis point calculations |

Block time estimates assume approximately 10 minutes per Stacks block.

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) v18 or later (for front-end tooling or test scripts)
- [Git](https://git-scm.com/)

### Install Clarinet

**macOS (Homebrew)**

```bash
brew install clarinet
```

**Linux / Windows (via cargo)**

```bash
cargo install clarinet
```

**Verify installation**

```bash
clarinet --version
```

### Clone the Repository

```bash
git clone https://github.com/your-org/faculty-pact.git
cd faculty-pact
```

### Initialize the Clarinet Project

If starting from scratch rather than cloning an existing project:

```bash
clarinet new faculty-pact
cd faculty-pact
```

Place the contract source file at:

```
contracts/faculty-pact.clar
```

Register it in `Clarinet.toml`:

```toml
[contracts.faculty-pact]
path = "contracts/faculty-pact.clar"
clarity_version = 3
epoch = "3.0"
```

### Check the Contract

```bash
clarinet check
```

A clean output with no errors confirms the contract is syntactically valid and all references resolve correctly.

---

## Testing

Clarinet supports both unit tests via the REPL and automated tests written in TypeScript using Vitest.

### Interactive REPL

```bash
clarinet console
```

Example session — register a faculty member and create a proposal:

```clarity
(contract-call? .faculty-pact register-faculty
  'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
  u1
  "Computer Science"
  "Alice Nguyen")

(contract-call? .faculty-pact create-proposal
  "Adopt New Grading Policy"
  "Transition to a 4.0 unweighted GPA scale across all departments."
  u1
  u144)
```

### Automated Tests

Generate a test scaffold:

```bash
clarinet test --watch
```

Tests live in the `tests/` directory. A minimal example:

```typescript
import { describe, expect, it } from "vitest";
import { Cl } from "@stacks/transactions";

describe("faculty-pact", () => {
  it("registers a faculty member", async () => {
    const { result } = simnet.callPublicFn(
      "faculty-pact",
      "register-faculty",
      [
        Cl.principal("ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM"),
        Cl.uint(1),
        Cl.stringAscii("Computer Science"),
        Cl.stringAscii("Alice Nguyen"),
      ],
      deployer
    );
    expect(result).toBeOk(Cl.bool(true));
  });
});
```

Run the full test suite:

```bash
clarinet test
```

---

## Deployment

### Testnet Deployment

1. **Configure your deployer account.** Add your testnet private key to the Clarinet network configuration or use the Hiro Wallet browser extension for manual deployment.

2. **Request testnet STX.** Use the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet) to fund the deployer address.

3. **Deploy via Clarinet:**

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. **Verify on the explorer.** Navigate to [explorer.hiro.so](https://explorer.hiro.so/?chain=testnet), search for your deployer address, and confirm the contract appears under the Contracts tab.

### Mainnet Deployment

1. **Audit the contract.** Before mainnet deployment, engage a third-party Clarity auditor and resolve all findings.

2. **Fund the deployer wallet.** Ensure the deployment address holds sufficient STX to cover transaction fees.

3. **Generate and review the deployment plan:**

```bash
clarinet deployments generate --mainnet
```

Review the generated plan at `deployments/default.mainnet-plan.yaml` before proceeding.

4. **Apply the deployment:**

```bash
clarinet deployments apply --mainnet
```

5. **Post-deployment setup.** Immediately after deployment, call `register-faculty` for initial admin principals and confirm `get-contract-owner` returns the expected address.

### Initial Setup Sequence

After deployment, perform these calls in order using an admin wallet:

```
1. register-faculty  — register at least one ROLE-ADMIN principal
2. register-faculty  — register ROLE-PROVOST and ROLE-DEAN principals
3. register-faculty  — onboard department chairs and faculty members
4. issue-mandate     — optionally issue a welcome mandate to establish quorum baseline
```

---

## Security Considerations

- **Owner key custody.** The `CONTRACT-OWNER` constant is fixed at deploy time to `tx-sender`. Use a hardware wallet or multisig arrangement for the deploying principal.
- **Admin role trust.** `ROLE-ADMIN` can register and deactivate any principal. Limit the number of admin-role holders and audit the `audit-log-count` map regularly.
- **No token transfers.** This contract does not hold or transfer STX or any SIP-010 tokens. Governance actions carry no financial risk from contract logic.
- **Off-chain notes integrity.** Tenure review notes are stored off-chain. The `notes-hash` field provides a binding reference but does not enforce off-chain storage availability. Institutions should use content-addressed storage (e.g., IPFS) to ensure note permanence.
- **Quorum sensitivity.** Quorum is calculated dynamically from `faculty-count`. Rapid deactivation of many members lowers the threshold. Monitor for unusual deactivation patterns that could manipulate quorum.
- **Block-time assumptions.** Minimum durations are expressed in blocks. Stacks block times can vary. For time-sensitive governance, use durations that provide comfortable buffers beyond the minimum constants.
- **No upgradeability.** The contract has no upgrade mechanism. Any logic changes require redeployment of a new contract version and migration of governance state off-chain.