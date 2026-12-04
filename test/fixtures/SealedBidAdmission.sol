// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.24;

import {TaskToken} from "../../contracts/TaskToken.sol";
import {ITaskToken} from "../../contracts/interfaces/ITaskToken.sol";
import {ITaskTender} from "../../contracts/interfaces/ITaskTender.sol";
import {ITaskAdmission} from "../../contracts/interfaces/ITaskAdmission.sol";
import {ISealedBidTender, AwardProfiles} from "../vendor/erc8469/src/ISealedBidTender.sol";
import {IAwardMechanism} from "../vendor/erc8469/src/IAwardMechanism.sol";

/// @author Ted (@haot3x)
/// @notice Test integration: one allocation-only award, one immutable task binding.
/// This adapter is not a kernel change or a general-purpose auction policy.
contract SealedBidAdmission is ITaskAdmission {
    TaskToken public immutable task;
    ISealedBidTender public immutable tender;
    address public immutable postedPrice;
    mapping(uint256 => ITaskToken.TaskBinding) public anchorOf;
    mapping(uint256 => bytes32) public tenderOf;

    constructor(TaskToken task_, ISealedBidTender tender_, address postedPrice_) {
        task = task_;
        tender = tender_;
        postedPrice = postedPrice_;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == type(ITaskAdmission).interfaceId;
    }

    function open(uint256 tokenId, uint64 commitDeadline, uint64 revealDeadline) external returns (bytes32 id) {
        require(msg.sender == task.updateAuthorityOf(tokenId), "policy: not publisher");
        require(task.admissionAuthorityOf(tokenId) == address(this), "policy: wrong slot");
        require(anchorOf[tokenId].version == 0, "policy: already opened");
        ITaskTender.TenderTerms memory terms = task.tenderTermsOf(tokenId);
        require(terms.maxCompletions == 1, "policy: single completion only");
        ITaskToken.TaskBinding memory anchor = task.taskOf(tokenId);
        id = tender.openTender(
            ISealedBidTender.TenderTerms({
                targetRef: keccak256(abi.encode(block.chainid, address(task), bytes32(tokenId))),
                mechanism: postedPrice,
                reserve: terms.rewardPerCompletion,
                units: 1,
                commitDeadline: commitDeadline,
                revealDeadline: revealDeadline,
                bond: 0,
                bondAsset: address(0),
                slashRecipient: address(0),
                maxBidders: 2,
                integrationProfile: AwardProfiles.ALLOCATION_ONLY,
                contentHash: anchor.taskHash
            })
        );
        anchorOf[tokenId] = anchor;
        tenderOf[tokenId] = id;
    }

    function admit(address taskContract, uint256 tokenId, address submitter, bytes32, uint64 taskVersion)
        external
        view
        returns (bool)
    {
        if (msg.sender != address(task) || taskContract != address(task)) return false;
        ITaskToken.TaskBinding memory anchor = anchorOf[tokenId];
        if (anchor.version == 0 || taskVersion != anchor.version) return false;
        bytes32 id = tenderOf[tokenId];
        if (tender.phaseOf(id) != ISealedBidTender.Phase.Awarded) return false;
        IAwardMechanism.Award[] memory awards = tender.awardOf(id);
        if (awards.length != 1 || awards[0].winner != submitter) return false;
        ITaskToken.TaskBinding memory live = task.taskOf(tokenId);
        return live.version == anchor.version && live.tdHash == anchor.tdHash && live.taskHash == anchor.taskHash;
    }
}
