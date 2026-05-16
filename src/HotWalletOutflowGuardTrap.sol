// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./ITrap.sol";
import "./HotWalletOutflowDeployConfig.sol";
import "./HotWalletOutflowTypes.sol";

interface IHotWalletRegistry {
    function active() external view returns (bool);
    function environmentId() external view returns (bytes32);
    function monitoredTarget() external view returns (address);
}

interface IHotWalletMetrics {
    function hotWalletMetrics() external view returns (HotWalletOutflowTypes.CollectOutput memory);
}

contract HotWalletOutflowGuardTrap is ITrap {
    uint8 public constant SCHEMA_VERSION = 1;
    uint256 public constant REQUIRED_SAMPLES = 3;
    uint256 public constant MAX_BLOCK_GAP = 25;
    uint256 public constant COLLECT_OUTPUT_ENCODED_SIZE = 23 * 32;
    uint256 public constant PER_BLOCK_LIMIT = 100 ether;
    uint256 public constant WINDOW_LIMIT = 250 ether;
    uint256 public constant MIN_RISK_AMOUNT = 25 ether;
    uint256 public constant MAX_NONCE_JUMP = 3;
    uint256 public constant BALANCE_DROP_BPS = 2_000;
    uint256 public constant MAX_ROUTER_ALLOWANCE = 500 ether;
    uint256 public constant MAX_BRIDGE_ALLOWANCE = 500 ether;

    bytes32 public constant RESPONSE_REASONS =
        HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW |
        HotWalletOutflowTypes.REASON_NEW_RECIPIENT_RISK |
        HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION |
        HotWalletOutflowTypes.REASON_NONCE_BURST |
        HotWalletOutflowTypes.REASON_BALANCE_CLIFF;

    function collect() external view returns (bytes memory) {
        address registry = HotWalletOutflowDeployConfig.REGISTRY;
        HotWalletOutflowTypes.CollectOutput memory out;
        out.schemaVersion = SCHEMA_VERSION;
        out.invariantId = HotWalletOutflowTypes.INVARIANT_ID;
        out.hotWallet = HotWalletOutflowDeployConfig.HOT_WALLET;
        out.blockNumber = block.number;
        out.readsOk = false;

        bool active;
        try IHotWalletRegistry(registry).active() returns (bool value) {
            active = value;
        } catch {
            out.status = HotWalletOutflowTypes.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        if (!active) {
            out.status = HotWalletOutflowTypes.STATUS_REGISTRY_INACTIVE;
            return abi.encode(out);
        }
        try IHotWalletRegistry(registry).environmentId() returns (bytes32 environmentId) {
            out.environmentId = environmentId;
        } catch {
            out.status = HotWalletOutflowTypes.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        address target;
        try IHotWalletRegistry(registry).monitoredTarget() returns (address value) {
            target = value;
        } catch {
            out.status = HotWalletOutflowTypes.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        if (target == address(0)) {
            out.status = HotWalletOutflowTypes.STATUS_TARGET_MISSING;
            return abi.encode(out);
        }
        try IHotWalletMetrics(target).hotWalletMetrics() returns (HotWalletOutflowTypes.CollectOutput memory metrics) {
            out = metrics;
            out.schemaVersion = SCHEMA_VERSION;
            out.invariantId = HotWalletOutflowTypes.INVARIANT_ID;
            out.environmentId = out.environmentId == bytes32(0) ? IHotWalletRegistry(registry).environmentId() : out.environmentId;
            out.hotWallet = out.hotWallet == address(0) ? HotWalletOutflowDeployConfig.HOT_WALLET : out.hotWallet;
            out.status = metrics.emergencyPaused ? HotWalletOutflowTypes.STATUS_ALREADY_PAUSED : HotWalletOutflowTypes.STATUS_OK;
        } catch {
            out.status = HotWalletOutflowTypes.STATUS_METRICS_CALL_FAILED;
        }
        return abi.encode(out);
    }

    function shouldRespond(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) return (false, bytes(""));

        (bool currentOk, HotWalletOutflowTypes.CollectOutput memory current) = _decode(data[0]);
        (bool previousOk, HotWalletOutflowTypes.CollectOutput memory previous) = _decode(data[1]);
        (bool oldestOk, HotWalletOutflowTypes.CollectOutput memory oldest) = _decode(data[REQUIRED_SAMPLES - 1]);
        if (!currentOk || !previousOk || !oldestOk) return (false, bytes(""));
        if (!_validWindow(data)) return (false, bytes(""));
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != HotWalletOutflowTypes.INVARIANT_ID) {
            return (false, bytes(""));
        }
        if (!current.readsOk || current.status != HotWalletOutflowTypes.STATUS_OK || current.emergencyPaused) {
            return (false, bytes(""));
        }

        bytes32 reasons = _criticalReasons(current, previous, oldest);
        if ((reasons & RESPONSE_REASONS) == bytes32(0)) return (false, bytes(""));

        uint8 severity = HotWalletOutflowTypes.SEVERITY_HIGH;
        if (
            (reasons & HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW) != bytes32(0) ||
            (reasons & HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION) != bytes32(0)
        ) {
            severity = HotWalletOutflowTypes.SEVERITY_CRITICAL;
        }

        return _incident(severity, reasons, current);
    }

    function shouldAlert(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) {
            return _syntheticAlert(
                HotWalletOutflowTypes.REASON_INVALID_SAMPLE_WINDOW,
                HotWalletOutflowTypes.STATUS_INVALID_METRICS
            );
        }

        (bool currentOk, HotWalletOutflowTypes.CollectOutput memory current) = _decode(data[0]);
        if (!currentOk) {
            return _syntheticAlert(
                HotWalletOutflowTypes.REASON_INVALID_METRICS,
                HotWalletOutflowTypes.STATUS_INVALID_METRICS
            );
        }

        bytes32 reasons;
        if (!_validWindow(data)) reasons |= HotWalletOutflowTypes.REASON_INVALID_SAMPLE_WINDOW;
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != HotWalletOutflowTypes.INVARIANT_ID) {
            reasons |= HotWalletOutflowTypes.REASON_INVALID_METRICS;
        }
        if (current.status == HotWalletOutflowTypes.STATUS_REGISTRY_INACTIVE) reasons |= HotWalletOutflowTypes.REASON_REGISTRY_INACTIVE;
        if (current.status == HotWalletOutflowTypes.STATUS_TARGET_MISSING) reasons |= HotWalletOutflowTypes.REASON_TARGET_MISSING;
        if (current.status == HotWalletOutflowTypes.STATUS_METRICS_CALL_FAILED) reasons |= HotWalletOutflowTypes.REASON_METRICS_FAILED;
        if (current.status == HotWalletOutflowTypes.STATUS_INVALID_METRICS || !current.readsOk) {
            reasons |= HotWalletOutflowTypes.REASON_INVALID_METRICS;
        }
        if (current.status == HotWalletOutflowTypes.STATUS_ALREADY_PAUSED || current.emergencyPaused) {
            reasons |= HotWalletOutflowTypes.REASON_ALREADY_PAUSED;
        }
        if (reasons == bytes32(0)) return (false, bytes(""));
        return _incident(HotWalletOutflowTypes.SEVERITY_WARNING, reasons, current);
    }

    function decodeAlertOutput(bytes calldata data) external pure returns (HotWalletOutflowTypes.Incident memory) {
        return abi.decode(data, (HotWalletOutflowTypes.Incident));
    }

    function _criticalReasons(
        HotWalletOutflowTypes.CollectOutput memory current,
        HotWalletOutflowTypes.CollectOutput memory previous,
        HotWalletOutflowTypes.CollectOutput memory oldest
    ) internal pure returns (bytes32 reasons) {
        uint256 windowOutboundValue = current.outboundValue + previous.outboundValue + oldest.outboundValue;
        if (
            current.outboundValue > PER_BLOCK_LIMIT ||
            windowOutboundValue > WINDOW_LIMIT
        ) {
            reasons |= HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW;
        }
        if (
            current.largestOutboundTransfer >= MIN_RISK_AMOUNT &&
            (!current.largestRecipientAllowlisted || current.recipientIsNew)
        ) {
            reasons |= HotWalletOutflowTypes.REASON_NEW_RECIPIENT_RISK;
        }
        if (
            current.approvalChanged &&
            (
                current.allowanceToRouters > MAX_ROUTER_ALLOWANCE ||
                current.allowanceToBridges > MAX_BRIDGE_ALLOWANCE
            )
        ) {
            reasons |= HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION;
        }
        if (
            current.walletNonce > previous.walletNonce &&
            current.walletNonce - previous.walletNonce > MAX_NONCE_JUMP
        ) {
            reasons |= HotWalletOutflowTypes.REASON_NONCE_BURST;
        }
        if (
            previous.totalValueApprox > current.totalValueApprox &&
            _dropBps(previous.totalValueApprox, current.totalValueApprox) >= BALANCE_DROP_BPS
        ) {
            reasons |= HotWalletOutflowTypes.REASON_BALANCE_CLIFF;
        }
    }

    function _validWindow(bytes[] calldata data) internal pure returns (bool) {
        (bool okPrevious, HotWalletOutflowTypes.CollectOutput memory previous) = _decode(data[0]);
        if (!okPrevious) return false;
        for (uint256 i = 1; i < data.length; i++) {
            (bool okSample, HotWalletOutflowTypes.CollectOutput memory sample) = _decode(data[i]);
            if (!okSample) return false;
            if (sample.schemaVersion != SCHEMA_VERSION) return false;
            if (sample.environmentId != previous.environmentId) return false;
            if (sample.hotWallet != previous.hotWallet) return false;
            if (previous.blockNumber <= sample.blockNumber) return false;
            if (previous.blockNumber - sample.blockNumber > MAX_BLOCK_GAP) return false;
            previous = sample;
        }
        return true;
    }

    function _decode(bytes calldata raw) internal pure returns (bool, HotWalletOutflowTypes.CollectOutput memory out) {
        if (raw.length != COLLECT_OUTPUT_ENCODED_SIZE) return (false, out);
        out.schemaVersion = uint8(_uintAt(raw, 0));
        out.status = uint8(_uintAt(raw, 1));
        out.invariantId = _wordAt(raw, 2);
        out.environmentId = _wordAt(raw, 3);
        out.hotWallet = _addressAt(raw, 4);
        out.blockNumber = _uintAt(raw, 5);
        out.ethBalance = _uintAt(raw, 6);
        out.stablecoinBalance = _uintAt(raw, 7);
        out.monitoredTokenBalance = _uintAt(raw, 8);
        out.totalValueApprox = _uintAt(raw, 9);
        out.outboundTransferCount = _uintAt(raw, 10);
        out.outboundValue = _uintAt(raw, 11);
        out.largestOutboundTransfer = _uintAt(raw, 12);
        out.largestRecipient = _addressAt(raw, 13);
        out.largestRecipientAllowlisted = _uintAt(raw, 14) != 0;
        out.recipientIsNew = _uintAt(raw, 15) != 0;
        out.allowanceToRouters = _uintAt(raw, 16);
        out.allowanceToBridges = _uintAt(raw, 17);
        out.approvalChanged = _uintAt(raw, 18) != 0;
        out.walletNonce = _uintAt(raw, 19);
        out.nonceJumped = _uintAt(raw, 20) != 0;
        out.readsOk = _uintAt(raw, 21) != 0;
        out.emergencyPaused = _uintAt(raw, 22) != 0;
        return (true, out);
    }

    function _wordAt(bytes calldata raw, uint256 index) internal pure returns (bytes32 word) {
        assembly {
            word := calldataload(add(raw.offset, mul(index, 32)))
        }
    }

    function _uintAt(bytes calldata raw, uint256 index) internal pure returns (uint256) {
        return uint256(_wordAt(raw, index));
    }

    function _addressAt(bytes calldata raw, uint256 index) internal pure returns (address) {
        return address(uint160(uint256(_wordAt(raw, index))));
    }

    function _dropBps(uint256 previousValue, uint256 currentValue) internal pure returns (uint256) {
        if (previousValue == 0 || currentValue >= previousValue) return 0;
        return ((previousValue - currentValue) * 10_000) / previousValue;
    }

    function _incident(uint8 severity, bytes32 reasons, HotWalletOutflowTypes.CollectOutput memory current)
        internal
        pure
        returns (bool, bytes memory)
    {
        return (
            true,
            abi.encode(
                HotWalletOutflowTypes.Incident({
                    invariantId: HotWalletOutflowTypes.INVARIANT_ID,
                    environmentId: current.environmentId,
                    hotWallet: current.hotWallet,
                    blockNumber: current.blockNumber,
                    reasonBitmap: reasons,
                    severity: severity,
                    current: current,
                    extraData: bytes("")
                })
            )
        );
    }

    function _syntheticAlert(bytes32 reasons, uint8 status) internal pure returns (bool, bytes memory) {
        HotWalletOutflowTypes.CollectOutput memory empty;
        return (
            true,
            abi.encode(
                HotWalletOutflowTypes.Incident({
                    invariantId: HotWalletOutflowTypes.INVARIANT_ID,
                    environmentId: bytes32(0),
                    hotWallet: address(0),
                    blockNumber: 0,
                    reasonBitmap: reasons,
                    severity: HotWalletOutflowTypes.SEVERITY_WARNING,
                    current: empty,
                    extraData: abi.encode(status)
                })
            )
        );
    }
}
