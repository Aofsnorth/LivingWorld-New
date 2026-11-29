"""Regression checks for the differential client's TCP stream framing."""
import socket
import unittest
from collections import deque

from difftest import Java263Bot, encode_varint


class FragmentedSocket:
    def __init__(self, chunks):
        self.chunks = deque(chunks)

    def recv(self, _size):
        value = self.chunks.popleft()
        if value is None:
            raise socket.timeout()
        return value


def make_bot(chunks):
    bot = Java263Bot.__new__(Java263Bot)
    bot.sock = FragmentedSocket(chunks)
    bot.rx_buf = bytearray()
    bot.compression_threshold = -1
    return bot


class FramingTests(unittest.TestCase):
    def test_timeout_after_length(self):
        body = encode_varint(42) + b"abc"
        bot = make_bot([encode_varint(len(body)), None, body])
        with self.assertRaises(socket.timeout):
            bot.recv_packet()
        self.assertEqual(bot.recv_packet(), (42, b"abc"))

    def test_timeout_inside_length_varint(self):
        body = encode_varint(42) + b"x" * 200
        prefix = encode_varint(len(body))
        bot = make_bot([prefix[:1], None, prefix[1:] + body])
        with self.assertRaises(socket.timeout):
            bot.recv_packet()
        self.assertEqual(bot.recv_packet(), (42, b"x" * 200))

    def test_move_closes_client_tick(self):
        bot = make_bot([])
        sent = []
        bot.send_packet = lambda pid, payload=b"": sent.append((pid, payload))
        bot.move_to(0.5, 100, 0.5)
        bot.move_to(0.5, 100, 0.5)
        self.assertEqual([pid for pid, _ in sent], [30, 13, 30, 13])


if __name__ == "__main__":
    unittest.main()
