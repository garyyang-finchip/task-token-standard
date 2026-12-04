// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.24;

import {ITaskAdmission} from "../../contracts/interfaces/ITaskAdmission.sol";

/// @title  AllowlistAdmission — example ERC-8414 admission policy
/// @notice Admits a submission iff its submitter is on a list kept by a curator.
///         The list is policy state, so `admit` stays a view; the kernel calls it
///         by STATICCALL before any slot or reward is reserved. A publisher that
///         names this policy at mint accepts the curator's list as the rule for
///         who may deliver. Example code for the Sepolia worked example; not
///         part of the ERC-8414 assets.
contract AllowlistAdmission is ITaskAdmission {
    address public immutable curator;
    mapping(address => bool) public allowed;

    event AllowedSet(address indexed submitter, bool allowed);

    constructor(address curator_) {
        require(curator_ != address(0), "Allowlist: zero curator");
        curator = curator_;
    }

    function setAllowed(address submitter, bool ok) external {
        require(msg.sender == curator, "Allowlist: not curator");
        allowed[submitter] = ok;
        emit AllowedSet(submitter, ok);
    }

    /// @inheritdoc ITaskAdmission
    function admit(address, uint256, address submitter, bytes32, uint64)
        external view returns (bool)
    {
        return allowed[submitter];
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == type(ITaskAdmission).interfaceId;
    }
}
