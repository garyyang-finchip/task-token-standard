// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {TaskToken} from "../contracts/TaskToken.sol";
import {ITaskTender} from "../contracts/interfaces/ITaskTender.sol";
import {ITaskAdmission} from "../contracts/interfaces/ITaskAdmission.sol";
import {HashlockVerifier} from "../contracts/verifiers/HashlockVerifier.sol";
import {VersionLockedAwardFixture} from "./VersionLockedSettlement.t.sol";

/// @author Ted (@haot3x)
/// @notice Isolates policy-frame gas from minting, kernel reservation and settlement.
/// The award is still a fixed fixture, not a sealed-bid or ACDF registry integration.
contract AdmissionGasTest is Test {
    TaskToken private task;
    VersionLockedAwardFixture private gate;
    uint256 private id;
    uint256 private constant BUDGET = 100_000;
    address private constant PUBLISHER = address(0xB0B);
    address private constant WINNER = address(0xCAFE);
    address private constant LOSER = address(0xBEEF);
    bytes32 private constant DOC = keccak256("document");
    bytes32 private constant ROOT = keccak256("root-v1");

    function setUp() public {
        task = new TaskToken("Admission gas", "TASK");
        HashlockVerifier inner = new HashlockVerifier();
        gate = new VersionLockedAwardFixture(task, inner);
        id = task.mintTask(PUBLISHER, PUBLISHER, address(inner), DOC, ROOT, "local:task",
            ITaskTender.TenderTerms(address(0), 1 ether, 3, 0, 0, 0, 0, 7 days), address(gate));
        vm.prank(PUBLISHER);
        gate.lock(id, WINNER);
        assertEq(task.ADMISSION_GAS(), BUDGET);
    }

    function _sample(address submitter, uint64 version, bool expected) private returns (uint256 used) {
        bytes memory input = abi.encodeCall(ITaskAdmission.admit,
            (address(task), id, submitter, keccak256("result"), version));
        vm.prank(address(task));
        (bool ok, bytes memory output) = address(gate).staticcall{gas: BUDGET}(input);
        Vm.Gas memory metered = vm.lastCallGas(); // callee frame, including nested taskOf
        assertTrue(ok, "policy must return within the kernel budget");
        assertEq(output.length, 32);
        assertEq(abi.decode(output, (bool)), expected);
        assertEq(metered.gasLimit, BUDGET, "measure the policy frame, not its nested read");
        assertEq(metered.gasTotalUsed + metered.gasRemaining, BUDGET);
        used = metered.gasTotalUsed;
        assertLt(used, BUDGET);
    }

    function _pair(string memory name, address submitter, uint64 version, bool expected) private {
        // Clear fixture/setup warmth, including all storage slots. This is a
        // conservative isolated call; the real kernel reads some task slots first.
        vm.cool(address(task));
        vm.cool(address(gate));
        uint256 cold = _sample(submitter, version, expected);
        uint256 warm = _sample(submitter, version, expected);
        assertGt(cold, warm, "storage/account warming must be observable");
        emit log_named_uint(string.concat(name, " cold policy gas"), cold);
        emit log_named_uint(string.concat(name, " warm policy gas"), warm);
        emit log_named_uint(string.concat(name, " cold headroom"), BUDGET - cold);
    }

    function test_gasV1WinnerAdmission() public { _pair("v1 winner", WINNER, 1, true); }

    function test_gasWrongWinnerRefusal() public { _pair("wrong winner", LOSER, 1, false); }

    function test_gasStaleV1AwardAfterV2Update() public {
        vm.prank(PUBLISHER);
        task.updateTask(id, DOC, keccak256("root-v2"));
        _pair("stale award v2", WINNER, 2, false);
    }

    function test_gasOldRootDoesNotRestoreV1Award() public {
        vm.startPrank(PUBLISHER);
        task.updateTask(id, DOC, keccak256("root-v2"));
        task.updateTask(id, DOC, ROOT);
        vm.stopPrank();
        _pair("old root v3", WINNER, 3, false);
    }
}
