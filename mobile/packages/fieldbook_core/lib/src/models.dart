import 'status.dart';

DateTime _dt(Object? v) => DateTime.parse(v as String).toUtc();
String _iso(DateTime d) => d.toUtc().toIso8601String();

class Customer {
  const Customer({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.address,
    this.notes,
    this.version = 0,
    this.pending = false,
  });

  final String id;
  final String name;
  final String? phone, email, address, notes;

  /// Server version this row was last synced at; 0 = never synced.
  final int version;

  /// True while a local edit is waiting in the outbox.
  final bool pending;

  factory Customer.fromServer(Map<String, dynamic> j) => Customer(
        id: j['id'] as String,
        name: j['name'] as String,
        phone: j['phone'] as String?,
        email: j['email'] as String?,
        address: j['address'] as String?,
        notes: j['notes'] as String?,
        version: j['version'] as int,
      );

  /// Writable fields in the shape `/sync/push` accepts.
  Map<String, dynamic> toData() => {
        'name': name,
        'phone': phone,
        'email': email,
        'address': address,
        'notes': notes,
      };

  Customer copyWith({
    String? name,
    String? phone,
    String? email,
    String? address,
    String? notes,
    int? version,
    bool? pending,
  }) =>
      Customer(
        id: id,
        name: name ?? this.name,
        phone: phone ?? this.phone,
        email: email ?? this.email,
        address: address ?? this.address,
        notes: notes ?? this.notes,
        version: version ?? this.version,
        pending: pending ?? this.pending,
      );

  @override
  bool operator ==(Object other) =>
      other is Customer &&
      other.id == id &&
      other.name == name &&
      other.phone == phone &&
      other.email == email &&
      other.address == address &&
      other.notes == notes &&
      other.version == version &&
      other.pending == pending;
  @override
  int get hashCode =>
      Object.hash(id, name, phone, email, address, notes, version, pending);
}

class Service {
  const Service({
    required this.id,
    required this.name,
    this.description,
    required this.durationMinutes,
    this.priceCents = 0,
    this.version = 0,
    this.pending = false,
  });

  final String id, name;
  final String? description;
  final int durationMinutes, priceCents, version;
  final bool pending;

  factory Service.fromServer(Map<String, dynamic> j) => Service(
        id: j['id'] as String,
        name: j['name'] as String,
        description: j['description'] as String?,
        durationMinutes: j['duration_minutes'] as int,
        priceCents: j['price_cents'] as int,
        version: j['version'] as int,
      );

  Map<String, dynamic> toData() => {
        'name': name,
        'description': description,
        'duration_minutes': durationMinutes,
        'price_cents': priceCents,
      };

  Service copyWith({
    String? name,
    String? description,
    int? durationMinutes,
    int? priceCents,
    int? version,
    bool? pending,
  }) =>
      Service(
        id: id,
        name: name ?? this.name,
        description: description ?? this.description,
        durationMinutes: durationMinutes ?? this.durationMinutes,
        priceCents: priceCents ?? this.priceCents,
        version: version ?? this.version,
        pending: pending ?? this.pending,
      );
}

class Job {
  const Job({
    required this.id,
    required this.customerId,
    required this.serviceId,
    this.title,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    this.location,
    this.notes,
    this.version = 0,
    this.pending = false,
  });

  final String id, customerId, serviceId;
  final String? title, location, notes;
  final JobStatus status;
  final DateTime startsAt, endsAt;
  final int version;
  final bool pending;

  factory Job.fromServer(Map<String, dynamic> j) => Job(
        id: j['id'] as String,
        customerId: j['customer_id'] as String,
        serviceId: j['service_id'] as String,
        title: j['title'] as String?,
        status: JobStatus.parse(j['status'] as String),
        startsAt: _dt(j['starts_at']),
        endsAt: _dt(j['ends_at']),
        location: j['location'] as String?,
        notes: j['notes'] as String?,
        version: j['version'] as int,
      );

  /// Writable fields (status travels as its own `status` mutation).
  Map<String, dynamic> toData() => {
        'customer_id': customerId,
        'service_id': serviceId,
        'title': title,
        'starts_at': _iso(startsAt),
        'ends_at': _iso(endsAt),
        'location': location,
        'notes': notes,
      };

  bool overlaps(Job other) =>
      id != other.id &&
      status.isActive &&
      other.status.isActive &&
      startsAt.isBefore(other.endsAt) &&
      other.startsAt.isBefore(endsAt);

  Job copyWith({
    String? customerId,
    String? serviceId,
    String? title,
    JobStatus? status,
    DateTime? startsAt,
    DateTime? endsAt,
    String? location,
    String? notes,
    int? version,
    bool? pending,
  }) =>
      Job(
        id: id,
        customerId: customerId ?? this.customerId,
        serviceId: serviceId ?? this.serviceId,
        title: title ?? this.title,
        status: status ?? this.status,
        startsAt: startsAt ?? this.startsAt,
        endsAt: endsAt ?? this.endsAt,
        location: location ?? this.location,
        notes: notes ?? this.notes,
        version: version ?? this.version,
        pending: pending ?? this.pending,
      );
}

enum Entity { customer, service, job }

enum Op { create, update, delete, status }

/// A local change waiting to be pushed.
class OutboxItem {
  const OutboxItem({
    required this.seq,
    required this.idempotencyKey,
    required this.entity,
    required this.op,
    required this.entityId,
    this.baseVersion,
    required this.clientUpdatedAt,
    required this.data,
    this.attempts = 0,
    this.lastError,
  });

  final int seq;
  final String idempotencyKey, entityId;
  final Entity entity;
  final Op op;
  final int? baseVersion;
  final DateTime clientUpdatedAt;
  final Map<String, dynamic> data;
  final int attempts;
  final String? lastError;

  Map<String, dynamic> toMutation() => {
        'idempotency_key': idempotencyKey,
        'entity': entity.name,
        'op': op.name,
        'id': entityId,
        if (baseVersion != null) 'base_version': baseVersion,
        'client_updated_at': _iso(clientUpdatedAt),
        'data': data,
      };
}

/// A conflict the server reported for one of our pushes.
class LocalConflict {
  const LocalConflict({
    required this.id,
    required this.entity,
    required this.entityId,
    required this.resolution,
    required this.reason,
    required this.fields,
    required this.createdAt,
  });
  final int id;
  final Entity entity;
  final String entityId, resolution, reason;
  final List<String> fields;
  final DateTime createdAt;
}
