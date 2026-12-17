// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ReyesFelinosCertificate as RF} from "../../src/ReyesFelinosCertificate.sol";

/// @notice Stand-in "stranger" account. Echidna calls through it to try
///         privileged actions as a non-admin.
contract Stranger {
    function call(address target, bytes calldata data) external returns (bool ok) {
        (ok,) = target.call(data);
    }
}

/// @notice Echidna property harness. This contract IS an admin (it deploys RF
///         with itself in the list) so it can drive the full lifecycle, while
///         `stranger` must always fail. Properties start with `echidna_`.
contract EchidnaRF {
    RF internal rf;
    Stranger internal stranger;

    bool internal strangerSucceeded;
    bool internal strangerMoved;
    bytes32[] internal hashes;
    uint256[] internal revoked;

    constructor() {
        // The stranger is also the custodian: it HOLDS every token, which is the
        // strongest attacker position, and still must never be able to move one.
        stranger = new Stranger();
        address[] memory admins = new address[](1);
        admins[0] = address(this);
        rf = new RF(admins, address(stranger), "https://x/");
    }

    function _cat() internal view returns (RF.Cat memory) {
        uint64 born = block.timestamp > 1 ? uint64(block.timestamp - 1) : 1;
        return RF.Cat("Aslan", "Bengal", "Male", born, "Brown", "TICA", "Zeus", "Nala");
    }

    function _id(uint256 x) internal view returns (uint256) {
        uint256 t = rf.totalIssued();
        return t == 0 ? 1 : (x % t) + 1;
    }

    // ───── actions as admin ─────

    function issue(bytes32 h) external {
        try rf.issue(RF.IssueParams(_cat(), h, bytes32(0), bytes32(0))) {
            hashes.push(h);
        } catch {}
    }

    function revoke(uint256 x) external {
        uint256 id = _id(x);
        try rf.revoke(id, "r") {
            revoked.push(id);
        } catch {}
    }

    function burn(uint256 x) external {
        try rf.burn(_id(x)) {} catch {}
    }

    function setPhoto(uint256 x, bytes32 p) external {
        try rf.setPhoto(_id(x), p) {} catch {}
    }

    // ───── attacks as stranger ─────

    function strangerIssue(bytes32 h) external {
        if (stranger.call(address(rf), abi.encodeCall(RF.issue, (RF.IssueParams(_cat(), h, 0, 0))))) {
            strangerSucceeded = true;
        }
    }

    function strangerRevoke(uint256 x) external {
        if (stranger.call(address(rf), abi.encodeCall(RF.revoke, (_id(x), "x")))) strangerSucceeded = true;
    }

    function strangerBurn(uint256 x) external {
        if (stranger.call(address(rf), abi.encodeCall(RF.burn, (_id(x))))) strangerSucceeded = true;
    }

    function strangerAddSelf() external {
        if (stranger.call(address(rf), abi.encodeCall(RF.addAdmin, (address(stranger))))) strangerSucceeded = true;
    }

    function strangerTransfer(uint256 x) external {
        uint256 id = _id(x);
        if (stranger.call(address(rf), abi.encodeWithSignature("transferFrom(address,address,uint256)", address(stranger), address(0xBEEF), id))) {
            strangerMoved = true;
        }
    }

    // ───── properties ─────

    function echidna_stranger_never_acts() external view returns (bool) {
        return !strangerSucceeded && !rf.isAdmin(address(stranger));
    }

    function echidna_stranger_never_moves_tokens() external view returns (bool) {
        return !strangerMoved;
    }

    function echidna_supply_matches_issued_hashes() external view returns (bool) {
        return rf.totalIssued() == hashes.length;
    }

    function echidna_code_hash_never_reused() external view returns (bool) {
        for (uint256 i; i < hashes.length; ++i) {
            if (rf.tokenOfCodeHash(hashes[i]) != i + 1) return false;
        }
        return true;
    }

    function echidna_revoked_never_valid() external view returns (bool) {
        for (uint256 i; i < revoked.length; ++i) {
            if (rf.getCertificate(revoked[i]).status == RF.Status.Valid) return false;
        }
        return true;
    }

    function echidna_always_one_admin() external view returns (bool) {
        return rf.adminCount() >= 1;
    }
}
