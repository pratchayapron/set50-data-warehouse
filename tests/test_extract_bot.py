"""Tests for the BOT API extract step. No network: the HTTP session is faked."""
from datetime import date

import pytest

from src import extract_bot


def test_date_chunks_never_exceed_31_days():
    chunks = extract_bot.date_chunks(date(2024, 1, 1), date(2024, 3, 15))
    assert chunks[0] == (date(2024, 1, 1), date(2024, 1, 31))
    assert chunks[-1][1] == date(2024, 3, 15)
    for start, end in chunks:
        assert (end - start).days + 1 <= 31
    # chunks touch each other with no gap and no overlap
    for (_, prev_end), (next_start, _) in zip(chunks, chunks[1:]):
        assert (next_start - prev_end).days == 1


def test_date_chunks_single_day():
    assert extract_bot.date_chunks(date(2024, 1, 1), date(2024, 1, 1)) == [
        (date(2024, 1, 1), date(2024, 1, 1))]


# Shape copied from the official OpenAPI example of DAILY_AVG_EXG_RATE
FX_PAYLOAD = {"result": {"data": {"data_detail": [
    {"period": "2002-01-15", "currency_id": "USD", "currency_name_eng": "USA : DOLLAR (USD) ",
     "buying_sight": "43.7425000", "buying_transfer": "43.8400000",
     "selling": "44.0346000", "mid_rate": "43.8886000"},
    {"period": "", "currency_id": "", "currency_name_eng": "", "buying_sight": "",
     "buying_transfer": "", "selling": "", "mid_rate": ""},
]}}}


def test_parse_rows_drops_placeholder_row():
    rows = extract_bot.parse_rows(FX_PAYLOAD)
    assert len(rows) == 1
    assert rows[0]["currency_id"] == "USD"


def test_parse_rows_rejects_unknown_shape():
    with pytest.raises(extract_bot.BotApiError):
        extract_bot.parse_rows({"unexpected": True})


class FakeResponse:
    def __init__(self, status_code, payload=None, text=""):
        self.status_code = status_code
        self._payload = payload
        self.text = text

    def json(self):
        return self._payload


class FakeSession:
    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []

    def get(self, url, params=None, timeout=None):
        self.calls.append((url, params))
        return self.responses.pop(0)


def test_get_chunk_retries_server_error(monkeypatch):
    monkeypatch.setattr(extract_bot.time, "sleep", lambda s: None)
    session = FakeSession([FakeResponse(503), FakeResponse(200, FX_PAYLOAD)])
    rows = extract_bot.get_chunk(session, "/x/", {})
    assert len(rows) == 1 and len(session.calls) == 2


def test_get_chunk_bad_token_is_clear_error():
    session = FakeSession([FakeResponse(403, text="Access disallowed")])
    with pytest.raises(extract_bot.BotApiError, match="token"):
        extract_bot.get_chunk(session, "/x/", {})


def test_quota_stops_but_keeps_rows(monkeypatch):
    monkeypatch.setattr(extract_bot.time, "sleep", lambda s: None)
    session = FakeSession([FakeResponse(200, FX_PAYLOAD), FakeResponse(429)])
    rows = extract_bot.fetch_series(session, "fx", date(2024, 1, 1), date(2024, 2, 15))
    assert len(rows) == 1
