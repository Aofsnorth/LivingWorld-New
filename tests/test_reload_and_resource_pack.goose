// Wave 11 / M2+M7 Reload Manager & Resource Pack Host tests.
import std;
import lw from "../src";
import lw.plugin.reload_manager;
import lw.plugin.resource_pack_host;

fn test_reload_commit_and_escalation() {
    var tx = plugin::ReloadTransaction {};
    assert(tx.phase == plugin::RELOAD_PHASE_IDLE);
    assert(plugin::reload_tx_stage(tx, "ext.a", 1, 1, true, true, false) == plugin::RELOAD_ERR_INVALID_PHASE);

    assert(plugin::reload_tx_begin(tx));
    assert(tx.phase == plugin::RELOAD_PHASE_VALIDATING);
    assert(tx.tx_id == 1);
    assert(!plugin::reload_tx_begin(tx));

    assert(plugin::reload_tx_stage(tx, "", 1, 1, true, true, false) == plugin::RELOAD_ERR_INVALID_ID);

    // Same or reduced capabilities allowed without escalation approval.
    let s0 = plugin::reload_tx_stage(tx, "ext.core", 0x07, 0x03, true, true, false);
    assert(s0 == 0);
    assert(plugin::reload_tx_stage(tx, "ext.core", 0x07, 0x03, true, true, false) == plugin::RELOAD_ERR_DUPLICATE);

    // Unapproved capability privilege escalation is rejected and counted.
    assert(plugin::reload_tx_stage(tx, "ext.elev", 0x01, 0x05, true, true, false) == plugin::RELOAD_ERR_ESCALATION);
    assert(tx.rejected_escalations == 1);

    // Explicit approval allows staging the escalated capability mask.
    let s1 = plugin::reload_tx_stage(tx, "ext.elev", 0x01, 0x05, true, true, true);
    assert(s1 == 1);
    assert(tx.entries[1].escalation_approved);

    assert(plugin::reload_tx_begin_disable(tx));
    assert(tx.phase == plugin::RELOAD_PHASE_DISABLING);
    assert(plugin::reload_tx_begin_enable(tx));
    assert(tx.phase == plugin::RELOAD_PHASE_ENABLING);

    let committed = plugin::reload_tx_commit(tx);
    assert(committed == 2);
    assert(tx.phase == plugin::RELOAD_PHASE_COMMITTED);
    assert(tx.commit_count == 1);
    assert(plugin::reload_tx_commit(tx) == plugin::RELOAD_ERR_INVALID_PHASE);
}

fn test_reload_rollback_restores_state() {
    var tx = plugin::ReloadTransaction {};
    assert(plugin::reload_tx_begin(tx));

    let i0 = plugin::reload_tx_stage(tx, "ext.alpha", 0x0F, 0x03, true, false, false);
    let i1 = plugin::reload_tx_stage(tx, "ext.beta", 0x01, 0x03, false, true, true);
    assert(i0 == 0 && i1 == 1);

    assert(plugin::reload_tx_begin_disable(tx));
    let restored = plugin::reload_tx_rollback(tx);
    assert(restored == 2);
    assert(tx.phase == plugin::RELOAD_PHASE_ROLLED_BACK);
    assert(tx.rollback_count == 1);

    // Rollback restores enabled_before and prev_cap_mask on every staged entry.
    assert(tx.entries[0].enabled_after == true);
    assert(tx.entries[0].next_cap_mask == 0x0F);
    assert(tx.entries[1].enabled_after == false);
    assert(tx.entries[1].next_cap_mask == 0x01);

    // New transaction can begin cleanly after rollback.
    assert(plugin::reload_tx_begin(tx));
    assert(tx.tx_id == 2);
    assert(tx.entries.len == 0);
}

fn test_rp_catalog_validation_and_queries() {
    var cat = plugin::ResourcePackCatalog {};
    plugin::rp_catalog_init(cat, 0);
    assert(cat.max_pack_bytes == plugin::RP_DEFAULT_MAX_PACK_BYTES);
    assert(cat.total_bytes == 0);

    let valid_sha1 = "0123456789abcdef0123456789abcdef01234567";
    let valid_uuid = "123e4567-e89b-12d3-a456-426614174000";

    // Reject invalid ID, zero size, and >100 MiB size cap.
    assert(
        plugin::rp_catalog_register(cat, "", plugin::PackTargetEdition.JAVA_26_3, "", valid_sha1, 1024, false)
            == plugin::RP_ERR_INVALID_ID,
    );
    assert(
        plugin::rp_catalog_register(cat, "zero_sz", plugin::PackTargetEdition.JAVA_26_3, "", valid_sha1, 0, false)
            == plugin::RP_ERR_TOO_LARGE,
    );
    assert(
        plugin::rp_catalog_register(
            cat,
            "too_big",
            plugin::PackTargetEdition.JAVA_26_3,
            "",
            valid_sha1,
            plugin::RP_DEFAULT_MAX_PACK_BYTES + 1,
            false,
        ) == plugin::RP_ERR_TOO_LARGE,
    );

    // Reject bad Java SHA-1 and bad Bedrock UUID.
    assert(
        plugin::rp_catalog_register(cat, "bad_sha", plugin::PackTargetEdition.JAVA_26_3, "", "not-a-sha1", 512, false)
            == plugin::RP_ERR_INVALID_SHA1,
    );
    assert(
        plugin::rp_catalog_register(
            cat,
            "bad_sha_chr",
            plugin::PackTargetEdition.JAVA_26_3,
            "",
            "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",
            512,
            false,
        ) == plugin::RP_ERR_INVALID_SHA1,
    );
    assert(
        plugin::rp_catalog_register(cat, "bad_uuid", plugin::PackTargetEdition.BEDROCK_26_66, "1234-bad", "", 512, false)
            == plugin::RP_ERR_INVALID_UUID,
    );
    assert(
        plugin::rp_catalog_register(cat, "both_no_uuid", plugin::PackTargetEdition.BOTH, "", valid_sha1, 512, false)
            == plugin::RP_ERR_INVALID_UUID,
    );
    assert(
        plugin::rp_catalog_register(cat, "both_no_sha", plugin::PackTargetEdition.BOTH, valid_uuid, "", 512, false)
            == plugin::RP_ERR_INVALID_SHA1,
    );

    // Register valid Java 26.3, Bedrock 26.66, and BOTH packs.
    let j_slot = plugin::rp_catalog_register(
        cat,
        "pack_java",
        plugin::PackTargetEdition.JAVA_26_3,
        "",
        valid_sha1,
        2048,
        true,
    );
    let b_slot = plugin::rp_catalog_register(
        cat,
        "pack_bedrock",
        plugin::PackTargetEdition.BEDROCK_26_66,
        valid_uuid,
        "",
        4096,
        false,
    );
    let both_slot = plugin::rp_catalog_register(
        cat,
        "pack_shared",
        plugin::PackTargetEdition.BOTH,
        valid_uuid,
        valid_sha1,
        8192,
        false,
    );
    assert(j_slot == 0 && b_slot == 1 && both_slot == 2);
    assert(cat.total_bytes == 14336);

    // Duplicate pack_id rejected.
    assert(
        plugin::rp_catalog_register(cat, "pack_java", plugin::PackTargetEdition.JAVA_26_3, "", valid_sha1, 1024, false)
            == plugin::RP_ERR_DUPLICATE,
    );

    // Edition counts and prompt checks.
    assert(plugin::rp_catalog_count_for_edition(cat, plugin::PackTargetEdition.JAVA_26_3) == 2);
    assert(plugin::rp_catalog_count_for_edition(cat, plugin::PackTargetEdition.BEDROCK_26_66) == 2);
    assert(plugin::rp_catalog_count_for_edition(cat, plugin::PackTargetEdition.BOTH) == 3);
    assert(plugin::rp_catalog_requires_prompt(cat, plugin::PackTargetEdition.JAVA_26_3));
    assert(!plugin::rp_catalog_requires_prompt(cat, plugin::PackTargetEdition.BEDROCK_26_66));

    // Deactivating required Java pack updates counts and prompt requirement.
    assert(plugin::rp_catalog_set_active(cat, "pack_java", false));
    assert(!plugin::rp_catalog_set_active(cat, "missing_pack", false));
    assert(plugin::rp_catalog_count_for_edition(cat, plugin::PackTargetEdition.JAVA_26_3) == 1);
    assert(!plugin::rp_catalog_requires_prompt(cat, plugin::PackTargetEdition.JAVA_26_3));
}

fn main() {
    test_reload_commit_and_escalation();
    test_reload_rollback_restores_state();
    test_rp_catalog_validation_and_queries();
    print("[PASS] test_reload_and_resource_pack");
}
