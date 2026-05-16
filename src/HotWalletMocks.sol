// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./HotWalletOutflowTypes.sol";

contract HotWalletRegistryMock {
    bool public active;
    bytes32 public environmentId = keccak256("MOCK_HOT_WALLET_MAINNET");
    address public monitoredTarget;
    address public responseExecutor;

    function setActive(bool value) external {
        active = value;
    }

    function setMonitoredTarget(address value) external {
        monitoredTarget = value;
    }

    function setResponseExecutor(address value) external {
        responseExecutor = value;
    }
}

contract HotWalletMock {
    HotWalletOutflowTypes.CollectOutput internal metrics;
    bool public emergencyPaused;
    bytes public lastIncident;

    error Paused();

    constructor() {
        metrics.schemaVersion = 1;
        metrics.invariantId = HotWalletOutflowTypes.INVARIANT_ID;
        metrics.hotWallet = address(this);
        metrics.readsOk = true;
    }

    function configureHealthy(bytes32 environmentId) external {
        metrics.environmentId = environmentId;
        metrics.hotWallet = address(this);
        metrics.ethBalance = 1_000 ether;
        metrics.stablecoinBalance = 500 ether;
        metrics.monitoredTokenBalance = 250 ether;
        metrics.totalValueApprox = 1_750 ether;
        metrics.outboundTransferCount = 1;
        metrics.outboundValue = 5 ether;
        metrics.largestOutboundTransfer = 5 ether;
        metrics.largestRecipient = address(0xBEEF);
        metrics.largestRecipientAllowlisted = true;
        metrics.recipientIsNew = false;
        metrics.allowanceToRouters = 25 ether;
        metrics.allowanceToBridges = 10 ether;
        metrics.approvalChanged = false;
        metrics.walletNonce = 5;
        metrics.nonceJumped = false;
        metrics.readsOk = true;
        metrics.emergencyPaused = false;
    }

    function simulateAttack(
        uint256 blockNumber,
        uint256 outboundValue,
        uint256 largestOutboundTransfer,
        bool recipientAllowlisted,
        bool isNewRecipient,
        uint256 allowanceToRouters,
        uint256 allowanceToBridges,
        bool approvalChanged,
        uint256 walletNonce
    ) external {
        if (emergencyPaused) revert Paused();
        metrics.blockNumber = blockNumber;
        metrics.outboundTransferCount = 4;
        metrics.outboundValue = outboundValue;
        metrics.largestOutboundTransfer = largestOutboundTransfer;
        metrics.largestRecipient = address(0xBAD);
        metrics.largestRecipientAllowlisted = recipientAllowlisted;
        metrics.recipientIsNew = isNewRecipient;
        metrics.allowanceToRouters = allowanceToRouters;
        metrics.allowanceToBridges = allowanceToBridges;
        metrics.approvalChanged = approvalChanged;
        metrics.walletNonce = walletNonce;
        metrics.nonceJumped = true;
        metrics.ethBalance = 700 ether;
        metrics.stablecoinBalance = 300 ether;
        metrics.monitoredTokenBalance = 100 ether;
        metrics.totalValueApprox = 1_100 ether;
    }

    function hotWalletMetrics() external view returns (HotWalletOutflowTypes.CollectOutput memory out) {
        out = metrics;
        out.blockNumber = block.number;
        out.emergencyPaused = emergencyPaused;
    }

    function pauseWithdrawals(bytes calldata incident) external {
        emergencyPaused = true;
        lastIncident = incident;
    }

    function freezeSettlement(bytes calldata incident) external {
        emergencyPaused = true;
        lastIncident = incident;
    }

    function revokeRouterApprovals(bytes calldata incident) external {
        metrics.allowanceToRouters = 0;
        metrics.allowanceToBridges = 0;
        lastIncident = incident;
    }
}
