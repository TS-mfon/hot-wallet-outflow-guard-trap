// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./HotWalletOutflowTypes.sol";

interface IHotWalletEmergencyController {
    function pauseWithdrawals(bytes calldata incident) external;
    function freezeSettlement(bytes calldata incident) external;
    function revokeRouterApprovals(bytes calldata incident) external;
    function emergencyPaused() external view returns (bool);
}

interface IHotWalletAlertSink {
    function notifyHotWalletIncident(HotWalletOutflowTypes.Incident calldata incident) external;
}

interface IHotWalletResponseRegistry {
    function active() external view returns (bool);
    function environmentId() external view returns (bytes32);
    function monitoredTarget() external view returns (address);
    function responseExecutor() external view returns (address);
}

contract HotWalletOutflowResponse {
    error NotDrosera();
    error WrongInvariant();
    error WrongEnvironment();
    error WrongTarget();
    error WrongResponseExecutor();
    error RegistryInactive();
    error NonActionableIncident();
    error TargetHasNoCode();
    error DuplicateIncident();
    error MitigationDidNotTakeEffect();

    IHotWalletResponseRegistry public immutable REGISTRY;
    address public immutable DROSERA_CALLER;
    IHotWalletAlertSink public immutable ALERT_SINK;
    mapping(bytes32 => bool) public handledIncident;

    event IncidentHandled(bytes32 indexed incidentHash, address indexed hotWallet, bytes32 reasons);
    event AlertSinkFailed(bytes32 indexed incidentHash);

    constructor(address registry_, address droseraCaller_, address alertSink_) {
        require(registry_ != address(0), "zero registry");
        require(droseraCaller_ != address(0), "zero drosera");
        REGISTRY = IHotWalletResponseRegistry(registry_);
        DROSERA_CALLER = droseraCaller_;
        ALERT_SINK = IHotWalletAlertSink(alertSink_);
    }

    modifier onlyDrosera() {
        if (msg.sender != DROSERA_CALLER) revert NotDrosera();
        _;
    }

    function handleIncident(HotWalletOutflowTypes.Incident calldata incident) external onlyDrosera {
        bytes32 incidentHash = keccak256(abi.encode(incident));
        if (handledIncident[incidentHash]) revert DuplicateIncident();
        handledIncident[incidentHash] = true;

        if (incident.invariantId != HotWalletOutflowTypes.INVARIANT_ID) revert WrongInvariant();
        if (!REGISTRY.active()) revert RegistryInactive();
        if (incident.environmentId != REGISTRY.environmentId()) revert WrongEnvironment();
        if (incident.hotWallet != REGISTRY.monitoredTarget()) revert WrongTarget();
        if (REGISTRY.responseExecutor() != address(this)) revert WrongResponseExecutor();
        if ((incident.reasonBitmap & _responseReasons()) == bytes32(0)) revert NonActionableIncident();
        if (incident.hotWallet.code.length == 0) revert TargetHasNoCode();

        bytes memory payload = abi.encode(incident);
        IHotWalletEmergencyController controller = IHotWalletEmergencyController(incident.hotWallet);

        if ((incident.reasonBitmap & HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION) != bytes32(0)) {
            controller.revokeRouterApprovals(payload);
        }
        if (
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW) != bytes32(0) ||
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_NEW_RECIPIENT_RISK) != bytes32(0) ||
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_BALANCE_CLIFF) != bytes32(0)
        ) {
            controller.pauseWithdrawals(payload);
        }
        if ((incident.reasonBitmap & HotWalletOutflowTypes.REASON_NONCE_BURST) != bytes32(0)) {
            controller.freezeSettlement(payload);
        }

        if (!controller.emergencyPaused()) revert MitigationDidNotTakeEffect();

        if (address(ALERT_SINK) != address(0)) {
            try ALERT_SINK.notifyHotWalletIncident(incident) {} catch {
                emit AlertSinkFailed(incidentHash);
            }
        }

        emit IncidentHandled(incidentHash, incident.hotWallet, incident.reasonBitmap);
    }

    function _responseReasons() internal pure returns (bytes32) {
        return HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW
            | HotWalletOutflowTypes.REASON_NEW_RECIPIENT_RISK
            | HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION
            | HotWalletOutflowTypes.REASON_NONCE_BURST
            | HotWalletOutflowTypes.REASON_BALANCE_CLIFF;
    }
}
