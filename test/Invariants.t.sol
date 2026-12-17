// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {ReyesFelinosCertificate as RF} from "../src/ReyesFelinosCertificate.sol";

/// @notice The handler is the only contract the fuzzer calls. It wraps every
///         action in try/catch and records "ghost" variables so the invariants
///         can compare the contract state against what really happened.
contract Handler is Test {
    RF public rf;
    address public custodian;
    address[] public actors; // first 3 are admins, the rest are strangers

    // ghost state
    uint256 public nonAdminSuccesses; // successful privileged calls by non-admins (must stay 0)
    uint256 public nonAdminTransfers; // successful token moves by non-admins (must stay 0)
    uint256 public issuedCount;
    bytes32[] public usedHashes;
    uint256[] public revokedIds;
    mapping(bytes32 => bool) public hashSeen;

    constructor(RF rf_, address custodian_, address[] memory actors_) {
        rf = rf_;
        custodian = custodian_;
        actors = actors_;
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _cat() internal view returns (RF.Cat memory) {
        return RF.Cat("Aslan", "Bengal", "Male", uint64(block.timestamp - 1 days), "Brown", "TICA", "Zeus", "Nala");
    }

    function issue(uint256 actorSeed, bytes32 codeHash) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        vm.prank(a);
        try rf.issue(RF.IssueParams(_cat(), codeHash, bytes32(0), bytes32(0))) {
            if (!admin) ++nonAdminSuccesses;
            ++issuedCount;
            usedHashes.push(codeHash);
        } catch {}
    }

    function revoke(uint256 actorSeed, uint256 id) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        id = rf.totalIssued() == 0 ? 1 : (id % rf.totalIssued()) + 1;
        vm.prank(a);
        try rf.revoke(id, "reason") {
            if (!admin) ++nonAdminSuccesses;
            revokedIds.push(id);
        } catch {}
    }

    function burn(uint256 actorSeed, uint256 id) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        id = rf.totalIssued() == 0 ? 1 : (id % rf.totalIssued()) + 1;
        vm.prank(a);
        try rf.burn(id) {
            if (!admin) ++nonAdminSuccesses;
        } catch {}
    }

    function setPhoto(uint256 actorSeed, uint256 id, bytes32 h) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        id = rf.totalIssued() == 0 ? 1 : (id % rf.totalIssued()) + 1;
        vm.prank(a);
        try rf.setPhoto(id, h) {
            if (!admin) ++nonAdminSuccesses;
        } catch {}
    }

    function transfer(uint256 actorSeed, uint256 id, uint256 toSeed) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        id = rf.totalIssued() == 0 ? 1 : (id % rf.totalIssued()) + 1;
        address owner;
        try rf.ownerOf(id) returns (address o) {
            owner = o;
        } catch {
            return;
        }
        vm.prank(owner);
        try rf.setApprovalForAll(a, true) {} catch {}
        vm.prank(a);
        try rf.transferFrom(owner, _actor(toSeed), id) {
            if (!admin) ++nonAdminTransfers;
        } catch {}
    }

    function addAdmin(uint256 actorSeed, uint256 targetSeed) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        vm.prank(a);
        try rf.addAdmin(_actor(targetSeed)) {
            if (!admin) ++nonAdminSuccesses;
        } catch {}
    }

    function removeAdmin(uint256 actorSeed, uint256 targetSeed) external {
        address a = _actor(actorSeed);
        bool admin = rf.isAdmin(a);
        vm.prank(a);
        try rf.removeAdmin(_actor(targetSeed)) {
            if (!admin) ++nonAdminSuccesses;
        } catch {}
    }

    function usedHashesLength() external view returns (uint256) {
        return usedHashes.length;
    }

    function revokedLength() external view returns (uint256) {
        return revokedIds.length;
    }

    function actorsLength() external view returns (uint256) {
        return actors.length;
    }
}

contract RFInvariants is StdInvariant, Test {
    RF internal rf;
    Handler internal h;

    function setUp() public {
        vm.warp(1_800_000_000);
        address custodian = makeAddr("custodian");
        address[] memory actors = new address[](6);
        for (uint256 i; i < 6; ++i) actors[i] = makeAddr(string.concat("actor", vm.toString(i)));
        address[] memory admins = new address[](3);
        for (uint256 i; i < 3; ++i) admins[i] = actors[i];
        rf = new RF(admins, custodian, "https://x/");
        h = new Handler(rf, custodian, actors);
        targetContract(address(h));
    }

    /// Only authorized accounts can change anything.
    function invariant_onlyAdminsCanActOrIncreaseSupply() public view {
        assertEq(h.nonAdminSuccesses(), 0);
        assertEq(rf.totalIssued(), h.issuedCount());
    }

    /// A code hash maps to exactly the token it was issued with, and is never reused.
    function invariant_codeHashMapsToOneToken() public view {
        uint256 n = h.usedHashesLength();
        for (uint256 i; i < n; ++i) {
            assertEq(rf.tokenOfCodeHash(h.usedHashes(i)), i + 1);
        }
    }

    /// Tokens only move through an admin.
    function invariant_tokensMoveOnlyViaAdmin() public view {
        assertEq(h.nonAdminTransfers(), 0);
    }

    /// A revoked certificate never returns to Valid.
    function invariant_revokedNeverValidAgain() public view {
        uint256 n = h.revokedLength();
        for (uint256 i; i < n; ++i) {
            assertTrue(rf.getCertificate(h.revokedIds(i)).status != RF.Status.Valid);
        }
    }

    /// There is always at least one admin and the counter matches reality.
    function invariant_adminCountConsistent() public view {
        uint256 real;
        for (uint256 i; i < h.actorsLength(); ++i) {
            if (rf.isAdmin(h.actors(i))) ++real;
        }
        assertEq(rf.adminCount(), real);
        assertGe(rf.adminCount(), 1);
    }
}
