"""Job status flow: scheduled -> en_route -> in_progress -> completed / cancelled."""
import enum


class JobStatus(str, enum.Enum):
    scheduled = "scheduled"
    en_route = "en_route"
    in_progress = "in_progress"
    completed = "completed"
    cancelled = "cancelled"


ALLOWED_TRANSITIONS: dict[JobStatus, frozenset[JobStatus]] = {
    JobStatus.scheduled: frozenset({JobStatus.en_route, JobStatus.cancelled}),
    JobStatus.en_route: frozenset({JobStatus.in_progress, JobStatus.scheduled, JobStatus.cancelled}),
    JobStatus.in_progress: frozenset({JobStatus.completed, JobStatus.cancelled}),
    JobStatus.completed: frozenset(),
    JobStatus.cancelled: frozenset(),
}

TERMINAL = frozenset({JobStatus.completed, JobStatus.cancelled})


class InvalidTransition(ValueError):
    def __init__(self, current: JobStatus, target: JobStatus):
        self.current, self.target = current, target
        super().__init__(f"Cannot move job from '{current.value}' to '{target.value}'")


def can_transition(current: JobStatus, target: JobStatus) -> bool:
    return target in ALLOWED_TRANSITIONS[current]


def ensure_transition(current: JobStatus, target: JobStatus) -> None:
    if not can_transition(current, target):
        raise InvalidTransition(current, target)
