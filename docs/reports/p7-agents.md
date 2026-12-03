# Module report — P7: field agents and cash handovers

**Status:** done · **Date:** 2026-12-03

## Delivered (new in the admin app; archive AdminAgentsScreen / AdminAgentDetailScreen / AdminCreateAgentScreen / agent receipts)
- **Agents & Customer Allocation** (`/admin/agents`): agent cards (avatar, name, masked phone, email, customers assigned,
  cash in hand, status), **New agent** (`agents.manage`), link to **Cash Handovers**.
- **Agent Workspace** (`/admin/agents/:id`): header (name, contact, last sign-in, status), tiles (collected today +
  count, cash in hand + handover due, customers, overdue), **Customers | Collections** switch (assigned customers with
  outstanding / next due / overdue → open loan; collections with receipt, channel, status, amount), **Account Control**
  (`agents.manage`): suspend/reactivate with reason, reset password (12+ chars, signs the agent out), link to
  Performance & targets.
- **Create Field Agent** (`/admin/agents/create`): name, work email, mobile (+91, 6–9 start), temporary password 12+.
- **Cash Handovers** (`/admin/handovers`): amount, agent, time, note; **Confirm received** (`payments.record`).
- Routing: `/agents/performance` and `/agents/create` are matched before `/agents/:id`.
- Fixed while testing: list rows inside cards had no visible tap ripple (now on their own Material layer).

## Server
No change — `/api/admin/agents*`, `/api/admin/handovers*` (covered by server `agents` + `fieldops` suites).

## Tests (`admin/test/agents_test.dart`)
exact paths/bodies (create, suspend, confirm handover) · list workload + cash, managers can add · underwriter can view but
not add/control · workspace figures, assigned customer + overdue, suspend needs a reason · create form validates every
field before sending · submitted handover confirm — 6 ✔. Admin total **114 passed**, analyze clean.
