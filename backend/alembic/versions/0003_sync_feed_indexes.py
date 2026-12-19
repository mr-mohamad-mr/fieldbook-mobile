"""sync feed indexes: (business_id, seq)

The change feed runs `WHERE business_id = ? AND seq > ? ORDER BY seq LIMIT n` on
customers, services and jobs. With only single-column indexes the planner picked
business_id, read every row of the business and sorted them in a temp B-tree on each
pull. A composite (business_id, seq) index makes it one range scan in seq order.
The old seq-only indexes are never usable on their own (seq is per business) and
only cost writes, so they are dropped.

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-19 10:00:00

"""
from typing import Sequence, Union

from alembic import op

revision: str = "0003"
down_revision: Union[str, Sequence[str], None] = "0002"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None

TABLES = ("customers", "services", "jobs")


def upgrade() -> None:
    for table in TABLES:
        with op.batch_alter_table(table, schema=None) as batch_op:
            batch_op.create_index(f"ix_{table}_business_seq", ["business_id", "seq"], unique=False)
            batch_op.drop_index(f"ix_{table}_seq")


def downgrade() -> None:
    for table in TABLES:
        with op.batch_alter_table(table, schema=None) as batch_op:
            batch_op.create_index(f"ix_{table}_seq", ["seq"], unique=False)
            batch_op.drop_index(f"ix_{table}_business_seq")
