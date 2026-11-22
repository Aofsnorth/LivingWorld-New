// LivingWorld (Goose Edition) Master Test Runner
import std;
import lw from "../src";
import test_core;
import test_gameplay;
import test_world;
import test_entity;
import test_crossplay;

fn main() {
    print("=== LivingWorld (Goose) Test Suite ===");
    test_core::run_all();
    test_gameplay::run_all();
    test_world::run_all();
    test_entity::run_all();
    test_crossplay::run_all();
    print("=== ALL TESTS PASSED ===");
}
