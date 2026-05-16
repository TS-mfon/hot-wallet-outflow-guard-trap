# Hot Wallet Outflow Guard

This Drosera-style trap monitors a known hot wallet or wallet module for abnormal outbound value flow, risky new recipients, approval escalation, nonce bursts, and sharp balance cliffs.

## Threat Model

The trap is designed for progressive hot-wallet compromise scenarios where an attacker begins draining funds or escalating approvals in a way that deviates from normal settlement operations. It does not claim to stop a fully atomic exploit that completes before a Drosera response lands.

## Invariant

The trap combines multiple bounded signals:

- outbound value must remain below configured per-block and rolling-window limits
- large transfers must not go to new or non-allowlisted recipients
- router and bridge approvals must not jump above configured ceilings
- wallet nonce must not burst unexpectedly without corresponding safe behavior
- total monitored value must not fall off a configured cliff

`collect()` returns a compact fixed-size snapshot of ETH, stablecoin value, monitored token value, outbound counts, largest recipient properties, allowance exposure, nonce state, and health flags.

## Response

`HotWalletOutflowResponse.handleIncident(...)` validates:

- Drosera caller
- invariant id
- environment id
- monitored hot wallet
- response executor wiring
- actionable reason bitmap

Containment behavior:

- `pauseWithdrawals(bytes)` for large unauthorized outflow, new-recipient risk, and balance cliff
- `revokeRouterApprovals(bytes)` for approval escalation
- `freezeSettlement(bytes)` for nonce bursts

The response verifies `emergencyPaused()` after containment. Alert sink failures are isolated and cannot block mitigation.

## Mock And Tests

The mock wallet exposes:

- `hotWalletMetrics()`
- `pauseWithdrawals(bytes)`
- `freezeSettlement(bytes)`
- `revokeRouterApprovals(bytes)`

The tests prove:

- healthy windows do not trigger
- large unauthorized outflow plus approval escalation triggers
- malformed/oversized windows alert but do not respond
- the response pauses the wallet and revokes approvals

## Deployment

1. Deploy a registry exposing `active()`, `environmentId()`, `monitoredTarget()`, and `responseExecutor()`.
2. Deploy a hot-wallet adapter exposing `hotWalletMetrics()`.
3. Generate `HotWalletOutflowDeployConfig.sol` with the deployed registry and hot-wallet addresses.
4. Deploy `HotWalletOutflowResponse(registry, droseraCaller, alertSink)`.
5. Set the registry response executor to the response contract.
6. Copy `drosera.toml.example` to `drosera.toml` and fill `response_contract`.
7. Build with `forge build`, dryrun with Drosera, then apply.

## Notes

For a production Safe-based wallet, the adapter should also consume Safe execution/module/owner/guard events and collapse them into bounded metrics rather than making the trap parse unbounded logs directly.
