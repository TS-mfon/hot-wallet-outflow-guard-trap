// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library HotWalletOutflowTypes {
    bytes32 internal constant INVARIANT_ID = keccak256("HOT_WALLET_OUTFLOW_GUARD_V1");

    uint8 internal constant STATUS_OK = 1;
    uint8 internal constant STATUS_REGISTRY_INACTIVE = 2;
    uint8 internal constant STATUS_TARGET_MISSING = 3;
    uint8 internal constant STATUS_METRICS_CALL_FAILED = 4;
    uint8 internal constant STATUS_INVALID_METRICS = 5;
    uint8 internal constant STATUS_ALREADY_PAUSED = 6;

    uint8 internal constant SEVERITY_WARNING = 1;
    uint8 internal constant SEVERITY_HIGH = 2;
    uint8 internal constant SEVERITY_CRITICAL = 3;

    bytes32 internal constant REASON_INVALID_SAMPLE_WINDOW = bytes32(uint256(1 << 0));
    bytes32 internal constant REASON_REGISTRY_INACTIVE = bytes32(uint256(1 << 1));
    bytes32 internal constant REASON_TARGET_MISSING = bytes32(uint256(1 << 2));
    bytes32 internal constant REASON_METRICS_FAILED = bytes32(uint256(1 << 3));
    bytes32 internal constant REASON_INVALID_METRICS = bytes32(uint256(1 << 4));
    bytes32 internal constant REASON_ALREADY_PAUSED = bytes32(uint256(1 << 5));
    bytes32 internal constant REASON_LARGE_UNAUTHORIZED_OUTFLOW = bytes32(uint256(1 << 6));
    bytes32 internal constant REASON_NEW_RECIPIENT_RISK = bytes32(uint256(1 << 7));
    bytes32 internal constant REASON_APPROVAL_ESCALATION = bytes32(uint256(1 << 8));
    bytes32 internal constant REASON_NONCE_BURST = bytes32(uint256(1 << 9));
    bytes32 internal constant REASON_BALANCE_CLIFF = bytes32(uint256(1 << 10));

    struct CollectOutput {
        uint8 schemaVersion;
        uint8 status;
        bytes32 invariantId;
        bytes32 environmentId;
        address hotWallet;
        uint256 blockNumber;
        uint256 ethBalance;
        uint256 stablecoinBalance;
        uint256 monitoredTokenBalance;
        uint256 totalValueApprox;
        uint256 outboundTransferCount;
        uint256 outboundValue;
        uint256 largestOutboundTransfer;
        address largestRecipient;
        bool largestRecipientAllowlisted;
        bool recipientIsNew;
        uint256 allowanceToRouters;
        uint256 allowanceToBridges;
        bool approvalChanged;
        uint256 walletNonce;
        bool nonceJumped;
        bool readsOk;
        bool emergencyPaused;
    }

    struct Incident {
        bytes32 invariantId;
        bytes32 environmentId;
        address hotWallet;
        uint256 blockNumber;
        bytes32 reasonBitmap;
        uint8 severity;
        CollectOutput current;
        bytes extraData;
    }
}
