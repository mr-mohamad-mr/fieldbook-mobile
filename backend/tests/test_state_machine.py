import pytest

from app.state_machine import ALLOWED_TRANSITIONS, InvalidTransition, JobStatus as S, can_transition, ensure_transition


def test_every_status_has_a_rule():
    assert set(ALLOWED_TRANSITIONS) == set(S)


@pytest.mark.parametrize(
    "a,b",
    [
        (S.scheduled, S.en_route),
        (S.scheduled, S.cancelled),
        (S.en_route, S.in_progress),
        (S.en_route, S.scheduled),
        (S.en_route, S.cancelled),
        (S.in_progress, S.completed),
        (S.in_progress, S.cancelled),
    ],
)
def test_allowed(a, b):
    assert can_transition(a, b)
    ensure_transition(a, b)


@pytest.mark.parametrize(
    "a,b",
    [
        (S.scheduled, S.in_progress),
        (S.scheduled, S.completed),
        (S.in_progress, S.scheduled),
        (S.in_progress, S.en_route),
        (S.completed, S.scheduled),
        (S.completed, S.cancelled),
        (S.cancelled, S.scheduled),
        (S.cancelled, S.completed),
        (S.scheduled, S.scheduled),
    ],
)
def test_forbidden(a, b):
    assert not can_transition(a, b)
    with pytest.raises(InvalidTransition):
        ensure_transition(a, b)


def test_terminal_states_have_no_exits():
    assert ALLOWED_TRANSITIONS[S.completed] == frozenset()
    assert ALLOWED_TRANSITIONS[S.cancelled] == frozenset()
