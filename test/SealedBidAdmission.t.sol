// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {TaskToken} from "../contracts/TaskToken.sol";
import {ITaskTender} from "../contracts/interfaces/ITaskTender.sol";
import {ITaskAdmission} from "../contracts/interfaces/ITaskAdmission.sol";
import {HashlockVerifier} from "../contracts/verifiers/HashlockVerifier.sol";
import {SealedBidAdmission} from "./fixtures/SealedBidAdmission.sol";
import {SealedBidTender} from "./vendor/erc8469/src/SealedBidTender.sol";
import {ISealedBidTender, AwardProfiles} from "./vendor/erc8469/src/ISealedBidTender.sol";
import {IAwardMechanism} from "./vendor/erc8469/src/IAwardMechanism.sol";
import {PostedPriceAward} from "./vendor/erc8469/src/mechanisms/PostedPriceAward.sol";

abstract contract SealedBidSetup is Test {
    TaskToken internal task;
    HashlockVerifier internal inner;
    SealedBidTender internal tender;
    SealedBidAdmission internal gate;
    uint256 internal tokenId;
    bytes32 internal tenderId;
    address internal constant PUBLISHER = address(0xB0B);
    address internal constant WINNER = address(0xCAFE);
    address internal constant LOSER = address(0xBEEF);
    bytes32 internal constant DOCUMENT = keccak256("fixed-price task document");
    bytes32 internal constant ROOT_V1 = keccak256("TaskRoot v1 with posted-price allocation policy");
    bytes32 internal constant ROOT_V2 = keccak256("TaskRoot v2 with changed requirements");
    bytes32 internal constant SALT = keccak256("test-only bid salt");
    uint256 internal constant REWARD = 1 ether;
    uint64 internal commitDeadline;
    uint64 internal revealDeadline;

    function setUp() public virtual {
        task = new TaskToken("Sealed-bid admission", "TASK");
        inner = new HashlockVerifier();
        tender = new SealedBidTender();
        gate = new SealedBidAdmission(task, tender, address(new PostedPriceAward()));
        tokenId = task.mintTask(
            PUBLISHER,
            PUBLISHER,
            address(inner),
            DOCUMENT,
            ROOT_V1,
            "local:task",
            ITaskTender.TenderTerms(address(0), REWARD, 1, 0, 0, 0, 0, 7 days),
            address(gate)
        );
        vm.startPrank(PUBLISHER);
        inner.commitAnswer(address(task), tokenId, sha256("answer"));
        vm.stopPrank();
        vm.deal(address(this), REWARD);
        task.fundTask{value: REWARD}(tokenId, REWARD);
        commitDeadline = uint64(block.timestamp + 1 hours);
        revealDeadline = uint64(block.timestamp + 2 hours);
    }

    function _open() internal {
        vm.prank(PUBLISHER);
        tenderId = gate.open(tokenId, commitDeadline, revealDeadline);
    }

    function _revealBoth() internal {
        vm.prank(WINNER);
        tender.commitBid(tenderId, keccak256(abi.encode(tenderId, WINNER, REWARD, SALT)));
        vm.prank(LOSER);
        tender.commitBid(tenderId, keccak256(abi.encode(tenderId, LOSER, REWARD, SALT)));
        vm.warp(commitDeadline + 1);
        // Reversing reveal order must not reverse posted-price commit priority.
        vm.prank(LOSER);
        tender.revealBid(tenderId, REWARD, SALT);
        vm.prank(WINNER);
        tender.revealBid(tenderId, REWARD, SALT);
    }

    function _award() internal {
        _open();
        _revealBoth();
        vm.warp(revealDeadline + 1);
        IAwardMechanism.Award[] memory awards = tender.finalize(tenderId);
        assertEq(awards.length, 1);
        assertEq(awards[0].winner, WINNER);
        assertEq(awards[0].price, REWARD);
    }

    function _update(bytes32 root) internal {
        vm.prank(PUBLISHER);
        task.updateTask(tokenId, DOCUMENT, root);
    }

    function _submit(address who) internal returns (uint256) {
        bytes32 result = sha256(abi.encodePacked(bytes("answer"), who));
        vm.prank(who);
        return task.submitFulfillment(tokenId, result, "local:result");
    }

    function _refused(address who) internal {
        uint256 count = task.submissionCountOf(tokenId);
        uint64 pending = task.pendingOf(tokenId);
        uint256 locked = task.lockedEscrowOf(tokenId);
        uint256 escrow = task.escrowBalanceOf(tokenId);
        bytes32 result = sha256(abi.encodePacked(bytes("answer"), who));
        vm.prank(who);
        vm.expectRevert(bytes("TaskToken: not admitted"));
        task.submitFulfillment(tokenId, result, "local:result");
        assertEq(task.submissionCountOf(tokenId), count);
        assertEq(task.pendingOf(tokenId), pending);
        assertEq(task.lockedEscrowOf(tokenId), locked);
        assertEq(task.escrowBalanceOf(tokenId), escrow);
    }
}

/// @author Ted (@haot3x)
/// @notice Real ERC-8469 commit/reveal/finalize and real TaskToken settlement.
contract SealedBidAdmissionTest is SealedBidSetup {
    function test_unopenedCommitAndRevealCannotReserveReward() public {
        _refused(WINNER);
        _open();
        _refused(WINNER);
        _revealBoth();
        _refused(WINNER);
    }

    function test_voidTenderCannotReserveReward() public {
        _open();
        vm.warp(revealDeadline + 1);
        tender.finalize(tenderId);
        assertEq(uint8(tender.phaseOf(tenderId)), uint8(ISealedBidTender.Phase.Void));
        _refused(WINNER);
    }

    function test_awardBindsTaskRootAndFixedReward() public {
        _award();
        ISealedBidTender.TenderTerms memory terms = tender.termsOf(tenderId);
        assertEq(terms.targetRef, keccak256(abi.encode(block.chainid, address(task), bytes32(tokenId))));
        assertEq(terms.contentHash, ROOT_V1);
        assertEq(terms.reserve, task.tenderTermsOf(tokenId).rewardPerCompletion);
        assertEq(terms.integrationProfile, AwardProfiles.ALLOCATION_ONLY);
        assertEq(terms.units, 1);
        assertEq(tender.requesterOf(tenderId), address(gate));
        _refused(LOSER);
        uint256 delivery = _submit(WINNER);
        assertEq(task.lockedEscrowOf(tokenId), REWARD);
        assertEq(task.submissionOf(tokenId, delivery).taskVersion, 1);
        task.settleFulfillment(tokenId, delivery, "answer");
        assertEq(WINNER.balance, REWARD);
        assertEq(LOSER.balance, 0);
        assertEq(task.escrowBalanceOf(tokenId), 0);
        assertEq(task.pendingOf(tokenId), 0);
        assertEq(task.completionsOf(tokenId), 1);
        vm.expectRevert(bytes("TaskToken: completions exhausted"));
        task.settleFulfillment(tokenId, delivery, "answer");
        assertEq(WINNER.balance, REWARD);
    }

    function test_onlyPublisherCanOpenOnce() public {
        vm.prank(LOSER);
        vm.expectRevert(bytes("policy: not publisher"));
        gate.open(tokenId, commitDeadline, revealDeadline);
        _open();
        vm.prank(PUBLISHER);
        vm.expectRevert(bytes("policy: already opened"));
        gate.open(tokenId, commitDeadline, revealDeadline);
    }

    function test_taskUpdateBeforeAwardRefusesStaleWinner() public {
        _open();
        _revealBoth();
        _update(ROOT_V2);
        vm.warp(revealDeadline + 1);
        tender.finalize(tenderId);
        assertEq(tender.awardOf(tenderId)[0].winner, WINNER);
        _refused(WINNER);
    }

    function test_oldDeliverySettlesAfterUpdateButNewDeliveryIsRefused() public {
        _award();
        uint256 delivery = _submit(WINNER);
        _update(ROOT_V2);
        _refused(WINNER);
        task.settleFulfillment(tokenId, delivery, "answer");
        assertEq(task.submissionOf(tokenId, delivery).taskVersion, 1);
        assertEq(WINNER.balance, REWARD);
        assertEq(task.completionsOf(tokenId), 1);
        assertEq(task.taskOf(tokenId).taskHash, ROOT_V2);
    }

    function test_restoringRootDoesNotRestoreOldAward() public {
        _award();
        _update(ROOT_V2);
        _update(ROOT_V1);
        assertEq(task.taskOf(tokenId).version, 3);
        _refused(WINNER);
    }

    function test_awardDoesNotReplaceAcceptanceProof() public {
        _award();
        uint256 delivery = _submit(WINNER);
        bytes32 beforeSubmission = keccak256(abi.encode(task.submissionOf(tokenId, delivery)));
        vm.expectRevert(bytes("TaskToken: verification failed"));
        task.settleFulfillment(tokenId, delivery, "wrong answer");
        assertEq(keccak256(abi.encode(task.submissionOf(tokenId, delivery))), beforeSubmission);
        assertEq(task.escrowBalanceOf(tokenId), REWARD);
        assertEq(task.lockedEscrowOf(tokenId), REWARD);
        assertEq(task.pendingOf(tokenId), 1);
        assertEq(task.completionsOf(tokenId), 0);
        assertEq(WINNER.balance, 0);
        task.settleFulfillment(tokenId, delivery, "answer");
        assertEq(WINNER.balance, REWARD);
    }

    function test_wrongCallerTargetOrVersionCannotAdmit() public {
        _award();
        assertFalse(gate.admit(address(task), tokenId, WINNER, bytes32(0), 1));
        vm.prank(address(task));
        assertFalse(gate.admit(address(0xBAD), tokenId, WINNER, bytes32(0), 1));
        vm.prank(address(task));
        assertFalse(gate.admit(address(task), tokenId + 1, WINNER, bytes32(0), 1));
        _update(ROOT_V2);
        vm.prank(address(task));
        assertFalse(gate.admit(address(task), tokenId, WINNER, bytes32(0), 1));
    }
}

contract SealedBidAdmissionGasTest is SealedBidSetup {
    uint256 private constant BUDGET = 100_000;

    function _sample(address who, uint64 version, bool expected) private returns (uint256) {
        bytes memory input =
            abi.encodeCall(ITaskAdmission.admit, (address(task), tokenId, who, keccak256("result"), version));
        vm.prank(address(task));
        (bool ok, bytes memory output) = address(gate).staticcall{gas: BUDGET}(input);
        Vm.Gas memory metered = vm.lastCallGas();
        assertTrue(ok, "policy must return within the kernel budget");
        assertEq(output.length, 32);
        assertEq(abi.decode(output, (bool)), expected);
        assertEq(metered.gasLimit, BUDGET, "measure policy frame including nested calls");
        assertEq(metered.gasTotalUsed + metered.gasRemaining, BUDGET);
        assertLt(metered.gasTotalUsed, BUDGET);
        return metered.gasTotalUsed;
    }

    function _pair(string memory name, address who, uint64 version, bool expected) private {
        assertEq(task.ADMISSION_GAS(), BUDGET);
        vm.cool(address(task));
        vm.cool(address(gate));
        vm.cool(address(tender));
        uint256 cold = _sample(who, version, expected);
        uint256 warm = _sample(who, version, expected);
        assertGt(cold, warm);
        emit log_named_uint(string.concat(name, " cold policy gas"), cold);
        emit log_named_uint(string.concat(name, " warm policy gas"), warm);
        emit log_named_uint(string.concat(name, " cold headroom"), BUDGET - cold);
    }

    function test_gasAwardedWinner() public {
        _award();
        _pair("awarded winner", WINNER, 1, true);
    }

    function test_gasWrongWinner() public {
        _award();
        _pair("wrong winner", LOSER, 1, false);
    }

    function test_gasBeforeAward() public {
        _open();
        _pair("before award", WINNER, 1, false);
    }

    function test_gasVoidTender() public {
        _open();
        vm.warp(revealDeadline + 1);
        tender.finalize(tenderId);
        _pair("void tender", WINNER, 1, false);
    }

    function test_gasStaleAward() public {
        _award();
        _update(ROOT_V2);
        _pair("stale award v2", WINNER, 2, false);
    }

    function test_gasRestoredRoot() public {
        _award();
        _update(ROOT_V2);
        _update(ROOT_V1);
        _pair("old root v3", WINNER, 3, false);
    }
}
