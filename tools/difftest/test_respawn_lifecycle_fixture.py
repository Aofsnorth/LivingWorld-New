import unittest

from respawn_lifecycle_fixture import player_pairing_groups, waypoint_window


def packet(name, payload=""):
    return {"packet": f"minecraft:{name}", "size": len(bytes.fromhex(payload)), "payload": payload}


class RespawnPairingTest(unittest.TestCase):
    def test_pairing_keeps_contents_and_order(self):
        marker = packet("bundle_delimiter")
        rows = [
            marker,
            packet("add_entity", "02"),
            packet("set_entity_data", "02"),
            packet("update_attributes", "02"),
            marker,
            packet("set_entity_data", "02"),
        ]
        self.assertEqual(player_pairing_groups(rows, 2), [[
            "minecraft:add_entity", "minecraft:set_entity_data", "minecraft:update_attributes",
        ]])
        self.assertEqual(player_pairing_groups(rows, 3), [])

    def test_unbundled_and_unterminated_adds_are_reported(self):
        add = packet("add_entity", "02")
        self.assertEqual(player_pairing_groups([add], 2), [["unbundled_add_entity"]])
        rows = [packet("bundle_delimiter"), add]
        self.assertEqual(player_pairing_groups(rows, 2), [["unterminated_bundle", "minecraft:add_entity"]])

    def test_bundle_markers_with_payload_are_invalid(self):
        with self.assertRaises(ValueError):
            player_pairing_groups([packet("bundle_delimiter", "ff")], 2)


class WaypointLifecycleTest(unittest.TestCase):
    def test_owner_window_preserves_packet_body_and_rejects_late_ordering(self):
        rows = [
            dict(packet("waypoint", "02"), ns=1),
            dict(packet("entity_event", "000000013c"), ns=2),
            dict(packet("waypoint", "010101"), ns=3),
            dict(packet("set_time"), ns=4),
            dict(packet("set_chunk_cache_center"), ns=10),
            dict(packet("waypoint", "000102"), ns=11),
            dict(packet("container_set_content"), ns=12),
            dict(packet("waypoint", "000103"), ns=13),
        ]
        death, respawn = waypoint_window(rows, 1, 9, "owner")
        self.assertEqual(death, ["death_poof", ("waypoint", "010101"), "set_time"])
        self.assertEqual(respawn, [
            "set_chunk_cache_center", ("waypoint", "000102"), "container_set_content",
            ("waypoint", "000103"),
        ])

    def test_observer_checks_order_against_victim_packets(self):
        rows = [
            dict(packet("update_attributes", "01"), ns=10),
            dict(packet("update_attributes", "02"), ns=11),
            dict(packet("waypoint", "000101"), ns=12),
            dict(packet("entity_position_sync", "01"), ns=13),
            dict(packet("entity_position_sync", "02"), ns=14),
        ]
        self.assertEqual(waypoint_window(rows, 2, 9, "observer"), ([], [
            "update_attributes", ("waypoint", "000101"), "entity_position_sync",
        ]))
