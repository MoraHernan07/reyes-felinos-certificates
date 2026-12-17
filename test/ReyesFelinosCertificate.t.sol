// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ReyesFelinosCertificate as RF} from "../src/ReyesFelinosCertificate.sol";

/// @notice Unit and fuzz tests. Each test name states the property it proves.
contract RFCertificateTest is Test {
    RF internal rf;
    address internal admin1 = makeAddr("admin1");
    address internal admin2 = makeAddr("admin2");
    address internal admin3 = makeAddr("admin3");
    address internal custodian = makeAddr("custodian");
    address internal attacker = makeAddr("attacker");

    function setUp() public {
        vm.warp(1_800_000_000);
        address[] memory admins = new address[](3);
        admins[0] = admin1;
        admins[1] = admin2;
        admins[2] = admin3;
        rf = new RF(admins, custodian, "https://reyesfelinos.com/certificados/fotos/");
    }

    // ───────── helpers ─────────

    function _params(bytes32 codeHash) internal pure returns (RF.IssueParams memory p) {
        p.cat = RF.Cat("Aslan", "Bengal", "Male", 1_772_000_000, "Brown rosetted", "TICA 2026-0481", "Zeus", "Nala");
        p.codeHash = codeHash;
    }

    function _issue(bytes32 codeHash) internal returns (uint256) {
        vm.prank(admin1);
        return rf.issue(_params(codeHash));
    }

    // ───────── deployment ─────────

    function test_constructor_setsAdminsAndCustodian() public view {
        assertTrue(rf.isAdmin(admin1) && rf.isAdmin(admin2) && rf.isAdmin(admin3));
        assertEq(rf.adminCount(), 3);
        assertEq(rf.custodian(), custodian);
    }

    function test_constructor_revertsOnEmptyOrDuplicateAdmins() public {
        address[] memory none = new address[](0);
        vm.expectRevert(RF.EmptyAdmins.selector);
        new RF(none, custodian, "");

        address[] memory dup = new address[](2);
        dup[0] = admin1;
        dup[1] = admin1;
        vm.expectRevert(RF.AlreadyAdmin.selector);
        new RF(dup, custodian, "");
    }

    // ───────── issuing ─────────

    function test_issue_mintsToCustodianAndStoresData() public {
        uint256 id = _issue(keccak256("RF8K3QW7MD2PXA9TCN"));
        assertEq(id, 1);
        assertEq(rf.ownerOf(1), custodian);
        RF.Certificate memory c = rf.getCertificate(1);
        assertEq(c.cat.name, "Aslan");
        assertEq(uint8(c.status), uint8(RF.Status.Valid));
        assertEq(c.issuedAt, block.timestamp);
    }

    function test_issue_onlyAdmin() public {
        vm.prank(attacker);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.issue(_params(keccak256("x")));
    }

    function test_issue_anyAdminCanIssue() public {
        vm.prank(admin2);
        rf.issue(_params(keccak256("a")));
        vm.prank(admin3);
        rf.issue(_params(keccak256("b")));
        assertEq(rf.totalIssued(), 2);
    }

    function test_issue_rejectsDuplicateCodeHash() public {
        _issue(keccak256("dup"));
        vm.prank(admin1);
        vm.expectRevert(RF.CodeAlreadyUsed.selector);
        rf.issue(_params(keccak256("dup")));
    }

    function test_issue_rejectsEmptyCode() public {
        vm.prank(admin1);
        vm.expectRevert(RF.EmptyCode.selector);
        rf.issue(_params(bytes32(0)));
    }

    function test_issue_rejectsQuoteInText() public {
        RF.IssueParams memory p = _params(keccak256("q"));
        p.cat.name = 'As"lan';
        vm.prank(admin1);
        vm.expectRevert(RF.InvalidText.selector);
        rf.issue(p);
    }

    function test_issue_rejectsFutureBirthDate() public {
        RF.IssueParams memory p = _params(keccak256("f"));
        p.cat.birthDate = uint64(block.timestamp + 1);
        vm.prank(admin1);
        vm.expectRevert(RF.InvalidDate.selector);
        rf.issue(p);
    }

    function test_verify_findsByHash_andMissesUnknown() public {
        _issue(keccak256("known"));
        (uint256 id, RF.Certificate memory c) = rf.verify(keccak256("known"));
        assertEq(id, 1);
        assertEq(c.cat.breed, "Bengal");
        (uint256 none,) = rf.verify(keccak256("unknown"));
        assertEq(none, 0);
    }

    function test_chipCommit_matchesOnlyExactCommit() public {
        RF.IssueParams memory p = _params(keccak256("chip"));
        p.chipCommit = keccak256(abi.encodePacked("CODE", "982000123456789"));
        vm.prank(admin1);
        rf.issue(p);
        assertTrue(rf.checkChip(1, p.chipCommit));
        assertFalse(rf.checkChip(1, keccak256("wrong")));
        _issue(keccak256("nochip"));
        assertFalse(rf.checkChip(2, bytes32(0))); // zero never matches
    }

    // ───────── photo ─────────

    function test_photo_changesAreVersionedAndOnlyForValid() public {
        _issue(keccak256("p"));
        vm.prank(admin2);
        rf.setPhoto(1, bytes32(uint256(1)));
        vm.prank(admin2);
        rf.setPhoto(1, bytes32(uint256(2)));
        RF.Certificate memory c = rf.getCertificate(1);
        assertEq(c.photoHash, bytes32(uint256(2)));
        assertEq(c.photoVersion, 2);

        vm.prank(admin1);
        rf.revoke(1, "typo");
        vm.prank(admin1);
        vm.expectRevert(RF.NotValid.selector);
        rf.setPhoto(1, bytes32(uint256(3)));
    }

    function test_photo_onlyAdmin() public {
        _issue(keccak256("p2"));
        vm.prank(attacker);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.setPhoto(1, bytes32(uint256(9)));
    }

    // ───────── revoke / burn ─────────

    function test_revoke_thenVerifyShowsRevoked() public {
        _issue(keccak256("r"));
        vm.prank(admin3);
        rf.revoke(1, "wrong data");
        (, RF.Certificate memory c) = rf.verify(keccak256("r"));
        assertEq(uint8(c.status), uint8(RF.Status.Revoked));
        assertGt(c.revokedAt, 0);
    }

    function test_revoke_cannotBeRepeated() public {
        _issue(keccak256("rr"));
        vm.startPrank(admin1);
        rf.revoke(1, "a");
        vm.expectRevert(RF.NotValid.selector);
        rf.revoke(1, "b");
        vm.stopPrank();
    }

    function test_burn_requiresRevokeFirst() public {
        _issue(keccak256("b"));
        vm.prank(admin1);
        vm.expectRevert(RF.NotRevoked.selector);
        rf.burn(1);
    }

    function test_burn_afterRevoke_keepsCodeReserved() public {
        _issue(keccak256("burn"));
        vm.startPrank(admin1);
        rf.revoke(1, "mistake");
        rf.burn(1);
        vm.stopPrank();

        vm.expectRevert(); // token no longer exists
        rf.ownerOf(1);
        assertEq(uint8(rf.getCertificate(1).status), uint8(RF.Status.Burned));

        vm.prank(admin1);
        vm.expectRevert(RF.CodeAlreadyUsed.selector); // the code can never be reissued
        rf.issue(_params(keccak256("burn")));
    }

    // ───────── transfer lock ─────────

    function test_transfer_holderCannotMoveToken() public {
        _issue(keccak256("t"));
        vm.prank(custodian);
        vm.expectRevert(RF.TransferRestricted.selector);
        rf.transferFrom(custodian, attacker, 1);
    }

    function test_transfer_approvedNonAdminCannotMoveToken() public {
        _issue(keccak256("t2"));
        vm.prank(custodian);
        rf.approve(attacker, 1);
        vm.prank(attacker);
        vm.expectRevert(RF.TransferRestricted.selector);
        rf.transferFrom(custodian, attacker, 1);
    }

    function test_transfer_adminCanMoveToken() public {
        _issue(keccak256("t3"));
        vm.prank(custodian);
        rf.setApprovalForAll(admin2, true);
        vm.prank(admin2);
        rf.transferFrom(custodian, makeAddr("newCustody"), 1);
        assertEq(rf.ownerOf(1), makeAddr("newCustody"));
    }

    // ───────── admin management ─────────

    function test_admin_addAndRemove() public {
        vm.prank(admin1);
        rf.addAdmin(attacker);
        assertTrue(rf.isAdmin(attacker));
        vm.prank(attacker);
        rf.removeAdmin(admin1);
        assertFalse(rf.isAdmin(admin1));
        assertEq(rf.adminCount(), 3);
    }

    function test_admin_cannotRemoveLast() public {
        vm.startPrank(admin1);
        rf.removeAdmin(admin2);
        rf.removeAdmin(admin3);
        vm.expectRevert(RF.LastAdmin.selector);
        rf.removeAdmin(admin1);
        vm.stopPrank();
    }

    function test_admin_nonAdminCannotManage() public {
        vm.startPrank(attacker);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.addAdmin(attacker);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.setCustodian(attacker);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.revoke(1, "x");
        vm.expectRevert(RF.NotAdmin.selector);
        rf.burn(1);
        vm.stopPrank();
    }

    // ───────── tokenURI ─────────

    function test_tokenURI_isDataUri() public {
        _issue(keccak256("uri"));
        string memory u = rf.tokenURI(1);
        assertEq(bytes(u)[0], bytes1("d"));
        assertGt(bytes(u).length, 60);
    }

    // ───────── fuzz ─────────

    /// @dev Any non-admin address is rejected on every privileged function.
    function testFuzz_nonAdminAlwaysRejected(address who, bytes32 h) public {
        vm.assume(!rf.isAdmin(who));
        vm.startPrank(who);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.issue(_params(h == 0 ? bytes32(uint256(1)) : h));
        vm.expectRevert(RF.NotAdmin.selector);
        rf.setPhoto(1, h);
        vm.expectRevert(RF.NotAdmin.selector);
        rf.revoke(1, "x");
        vm.expectRevert(RF.NotAdmin.selector);
        rf.burn(1);
        vm.stopPrank();
    }

    /// @dev Distinct code hashes always get distinct, sequential token ids.
    function testFuzz_issue_uniqueSequentialIds(bytes32 a, bytes32 b) public {
        vm.assume(a != 0 && b != 0 && a != b);
        uint256 ia = _issue(a);
        uint256 ib = _issue(b);
        assertEq(ib, ia + 1);
        assertEq(rf.tokenOfCodeHash(a), ia);
        assertEq(rf.tokenOfCodeHash(b), ib);
    }

    /// @dev Text with a forbidden character (control, quote, backslash) is always rejected.
    function testFuzz_issue_rejectsForbiddenChars(uint8 bad, uint8 pos) public {
        bytes1 ch = bytes1(bad);
        vm.assume(bad < 0x20 || bad == 0x22 || bad == 0x5C || bad == 0x7F);
        bytes memory name = bytes("Aslan");
        name[pos % name.length] = ch;
        RF.IssueParams memory p = _params(keccak256("fz"));
        p.cat.name = string(name);
        vm.prank(admin1);
        vm.expectRevert(RF.InvalidText.selector);
        rf.issue(p);
    }

    /// @dev Text longer than the limit is always rejected.
    function testFuzz_issue_rejectsTooLong(uint8 extra) public {
        uint256 len = 65 + (extra % 100);
        bytes memory name = new bytes(len);
        for (uint256 i; i < len; ++i) name[i] = "a";
        RF.IssueParams memory p = _params(keccak256("long"));
        p.cat.name = string(name);
        vm.prank(admin1);
        vm.expectRevert(RF.InvalidText.selector);
        rf.issue(p);
    }

    /// @dev A non-admin can never move a token, whoever holds it or is approved.
    function testFuzz_nonAdminCannotTransfer(address who, address to) public {
        vm.assume(!rf.isAdmin(who) && to != address(0) && who != address(0));
        _issue(keccak256("tf"));
        vm.prank(custodian);
        rf.setApprovalForAll(who, true);
        vm.prank(who);
        vm.expectRevert(RF.TransferRestricted.selector);
        rf.transferFrom(custodian, to, 1);
    }
}
