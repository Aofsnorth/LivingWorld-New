// LivingWorld (Goose Edition) Master Test Runner
import std;
import lw from "../src";
import test_core;
import test_gameplay;
import test_registries;
import test_world;
import test_async_terrain;
import test_entity;
import test_crossplay;
import test_server;
import test_area01_java_protocol;
import test_raknet_window;
import test_bedrock_dimension;
import test_bedrock_portal_loop;
import test_bedrock_session_coalesce;
import test_vanilla_parity;
import test_sctp_retx;
import test_sctp_cc;
import test_sctp_sack;
import test_mirror_coverage;
import test_bedrock_chunk_queue;
import test_bedrock_icr_bs07_05;

fn main() {
    print("=== LivingWorld (Goose) Test Suite ===");
    test_core::run_all();
    test_gameplay::run_all();
    test_registries::run_all();
    test_world::run_all();
    test_async_terrain::run_all();
    test_entity::run_all();
    test_crossplay::run_all();
    test_server::run_all();
    test_area01_java_protocol::run_all();
    test_raknet_window::run_all();
    test_bedrock_dimension::run_all();
    test_bedrock_portal_loop::run_all();
    test_bedrock_session_coalesce::run_all();
    test_vanilla_parity::run_all();
    test_sctp_retx::run_all();
    test_sctp_cc::run_all();
    test_sctp_sack::run_all();
    test_mirror_coverage::run_all();
    test_bedrock_chunk_queue::run_all();
    test_bedrock_icr_bs07_05::run_all();
    print("=== ALL TESTS PASSED ===");
}
