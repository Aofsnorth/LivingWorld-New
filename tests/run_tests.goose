// LivingWorld (Goose Edition) Master Test Runner
import std;
import lw from "../src";
import test_core;
import test_gameplay;
import test_world;

fn main() {
    print("=== LivingWorld (Goose) Test Suite ===");
    test_core::run_all();
    test_gameplay::run_all();
    test_world::run_all();
    print("=== ALL TESTS PASSED ===");
}
