// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../src/HotWalletOutflowGuardTrap.sol";
import "../src/HotWalletOutflowResponse.sol";
import "../src/HotWalletMocks.sol";

interface Vm {
    function etch(address target, bytes calldata newRuntimeBytecode) external;
    function roll(uint256 blockNumber) external;
    function expectRevert() external;
}

contract HotWalletOutflowGuardTrapTest {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    HotWalletOutflowGuardTrap trap;
    HotWalletRegistryMock registry;
    HotWalletMock wallet;

    address constant REGISTRY_ADDR = address(0x1000000000000000000000000000000000000001);

    function setUp() public {
        trap = new HotWalletOutflowGuardTrap();
        registry = new HotWalletRegistryMock();
        vm.etch(REGISTRY_ADDR, address(registry).code);
        registry = HotWalletRegistryMock(REGISTRY_ADDR);
        registry.setActive(true);

        wallet = new HotWalletMock();
        registry.setMonitoredTarget(address(wallet));
        wallet.configureHealthy(registry.environmentId());
    }

    function testHealthyWindowDoesNotTrigger() public {
        bytes[] memory data = _window();
        (bool respond,) = trap.shouldRespond(data);
        _assertFalse(respond, "healthy");
    }

    function testLargeUnauthorizedOutflowTriggers() public {
        bytes[] memory data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        wallet.simulateAttack(
            block.number + 2,
            150 ether,
            80 ether,
            false,
            true,
            900 ether,
            600 ether,
            true,
            10
        );
        vm.roll(block.number + 1);
        data[0] = trap.collect();

        (bool respond, bytes memory payload) = trap.shouldRespond(data);
        _assertTrue(respond, "respond");
        HotWalletOutflowTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        _assertTrue(
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_LARGE_UNAUTHORIZED_OUTFLOW) != bytes32(0),
            "outflow reason"
        );
        _assertTrue(
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_APPROVAL_ESCALATION) != bytes32(0),
            "approval reason"
        );
    }

    function testOversizedWindowAlerts() public {
        bytes[] memory data = new bytes[](4);
        (bool respond,) = trap.shouldRespond(data);
        _assertFalse(respond, "oversized respond");
        (bool alert, bytes memory payload) = trap.shouldAlert(data);
        _assertTrue(alert, "oversized alert");
        HotWalletOutflowTypes.Incident memory incident = trap.decodeAlertOutput(payload);
        _assertTrue(
            (incident.reasonBitmap & HotWalletOutflowTypes.REASON_INVALID_SAMPLE_WINDOW) != bytes32(0),
            "window reason"
        );
    }

    function testResponsePausesWalletAndRevokesApprovals() public {
        HotWalletOutflowResponse response = new HotWalletOutflowResponse(address(registry), address(this), address(0));
        registry.setResponseExecutor(address(response));

        bytes[] memory data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        wallet.simulateAttack(
            block.number + 2,
            150 ether,
            80 ether,
            false,
            true,
            900 ether,
            600 ether,
            true,
            10
        );
        vm.roll(block.number + 1);
        data[0] = trap.collect();
        (, bytes memory payload) = trap.shouldRespond(data);

        HotWalletOutflowTypes.Incident memory incident = abi.decode(payload, (HotWalletOutflowTypes.Incident));
        response.handleIncident(incident);
        _assertTrue(wallet.emergencyPaused(), "paused");
        HotWalletOutflowTypes.CollectOutput memory current = wallet.hotWalletMetrics();
        require(current.allowanceToRouters == 0, "router allowance");
        require(current.allowanceToBridges == 0, "bridge allowance");
        vm.expectRevert();
        wallet.simulateAttack(block.number + 2, 10 ether, 10 ether, false, true, 0, 0, false, 11);
    }

    function _window() internal returns (bytes[] memory data) {
        data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        vm.roll(block.number + 1);
        data[0] = trap.collect();
    }

    function _assertTrue(bool value, string memory message) internal pure {
        require(value, message);
    }

    function _assertFalse(bool value, string memory message) internal pure {
        require(!value, message);
    }
}
