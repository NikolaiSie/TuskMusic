"""audio in the database

Recordings made before this migration stay on the disk they were saved to; their captures
keep their notes and have no audio here.

Revision ID: 0002
Revises: 0001
Create Date: 2026-11-03 18:30:00.000000
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0002"
down_revision: str | None = "0001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("captures") as batch:
        batch.add_column(sa.Column("audio", sa.LargeBinary(), nullable=True))
        batch.drop_column("audio_path")


def downgrade() -> None:
    with op.batch_alter_table("captures") as batch:
        batch.add_column(
            sa.Column("audio_path", sa.String(length=512), nullable=False, server_default="")
        )
        batch.drop_column("audio")
