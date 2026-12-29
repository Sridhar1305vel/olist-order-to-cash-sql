# Proposed control: refunds on cancelled or unavailable orders

**Status:** built in SQL and tested on made-up data. Not reviewed or accepted by business users.

## Problem

767 cancelled or unavailable orders have payments but no line items (BRL 161,676.89, about 97% of exception value). The dataset has no refund status, so it cannot show whether these customers were refunded.

## Scope

- **In:** every cancelled or unavailable order with a payment above zero, with or without line items.
- **Out:** other payment mismatches, and the refund processing itself.

## Proposed process

```mermaid
flowchart TD
    A[Order paid] --> B{Cancelled or unavailable?}
    B -- No --> C[Normal fulfilment]
    B -- Yes --> D{Full refund confirmed?}
    D -- Yes --> E[Close]
    D -- No --> F[Add to exception queue]
    F --> G[Payments team investigates]
    G --> H{Resolved?}
    H -- Refunded or valid reason recorded --> E
    H -- Not within target time --> I[Escalate to team lead]
    I --> G
```

## Business requirements (MoSCoW)

| ID | Requirement | Priority |
|---|---|---|
| BR1 | Flag every paid, cancelled or unavailable order without a confirmed full refund. | Must |
| BR2 | Show the order ID, status, amount paid, amount refunded, payment type and age of each exception. | Must |
| BR3 | Close an exception only when fully refunded or when a reason is recorded. | Must |
| BR4 | Escalate exceptions still open after the target time. | Should |
| BR5 | Report open exceptions, their value and their age each week. | Could |

## User stories and acceptance criteria

**US1 (BR1, BR2).** As a payments analyst, I want a queue of unrefunded orders so that I can investigate them.
- Given a paid order is cancelled with no refund, when the daily check runs, then it appears once in the queue.
- Given part of the payment is refunded, then the order stays in the queue with the outstanding amount.

**US2 (BR3).** As a payments analyst, I want to close an exception with evidence so that decisions can be audited.
- Given no full refund and no reason, when I try to close it, then closing is blocked.
- When an exception is closed, then the user, date and reason are saved.

**US3 (BR4, BR5).** As a team lead, I want to see overdue exceptions so that I can act on them.
- Given an exception is open longer than the target time, then it is marked as escalated.
- The weekly report shows the count, value and age of open exceptions.

## Test cases (8 of 8 passed on made-up data)

Run with `sql/10_refund_control_tests.sql`. These are functional tests, not business user acceptance.

| ID | Scenario | Expected result | Requirement |
|---|---|---|---|
| T1 | Cancelled, paid, no refund | Flagged once | BR1, BR2 |
| T2 | Unavailable, paid, fully refunded | Not flagged | BR1 |
| T3 | Cancelled, partly refunded | Flagged with outstanding amount | BR1, BR2 |
| T4 | Cancelled, not paid | Not flagged | BR1 |
| T5 | Delivered, paid | Not flagged | BR1 |
| T6 | Close without refund or reason | Blocked | BR3 |
| T7 | Open past target time | Escalated | BR4 |
| T8 | Weekly report | Totals match the queue | BR5 |

## Assumptions and open questions

- Refund records can be obtained from the payment provider. Without them the control cannot work.
- The target time is 3 working days (an assumption to confirm with the payments team).
- How are voucher payments returned: as money or as a new voucher?
- Can an "unavailable" order later be fulfilled?
