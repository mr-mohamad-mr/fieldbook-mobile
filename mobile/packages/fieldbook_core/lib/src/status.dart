/// Job status flow, mirroring the backend state machine.
enum JobStatus {
  scheduled('scheduled'),
  enRoute('en_route'),
  inProgress('in_progress'),
  completed('completed'),
  cancelled('cancelled');

  const JobStatus(this.wire);
  final String wire;

  static JobStatus parse(String s) =>
      JobStatus.values.firstWhere((v) => v.wire == s,
          orElse: () => throw FormatException('Unknown job status: $s'));

  bool get isTerminal => this == completed || this == cancelled;

  /// Statuses that still hold a calendar slot.
  bool get isActive => !isTerminal;

  Set<JobStatus> get next => allowedTransitions[this]!;

  bool canMoveTo(JobStatus target) => next.contains(target);
}

const Map<JobStatus, Set<JobStatus>> allowedTransitions = {
  JobStatus.scheduled: {JobStatus.enRoute, JobStatus.cancelled},
  JobStatus.enRoute: {
    JobStatus.inProgress,
    JobStatus.scheduled,
    JobStatus.cancelled
  },
  JobStatus.inProgress: {JobStatus.completed, JobStatus.cancelled},
  JobStatus.completed: <JobStatus>{},
  JobStatus.cancelled: <JobStatus>{},
};

class InvalidTransition implements Exception {
  InvalidTransition(this.from, this.to);
  final JobStatus from;
  final JobStatus to;
  @override
  String toString() => "Cannot move job from '${from.wire}' to '${to.wire}'";
}
