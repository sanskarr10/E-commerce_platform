from alembic import context
from sqlalchemy import create_engine, text

from app.core.config import get_settings
from app.models import Base

target_metadata = Base.metadata
url = get_settings().database_url

# Kubernetes starts several replicas at once and each runs `alembic upgrade head` first. A session
# advisory lock makes them take turns: the first migrates, the rest then find nothing left to do.
MIGRATION_LOCK_KEY = 7_105_002


def run_migrations_offline() -> None:
    context.configure(url=url, target_metadata=target_metadata, literal_binds=True)
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online() -> None:
    engine = create_engine(url)
    with engine.connect() as connection:
        locked = connection.dialect.name == "postgresql"
        if locked:
            connection.execute(text("SELECT pg_advisory_lock(:key)"), {"key": MIGRATION_LOCK_KEY})
            connection.commit()  # ends the transaction; the session-level lock stays held
        try:
            context.configure(connection=connection, target_metadata=target_metadata)
            with context.begin_transaction():
                context.run_migrations()
        finally:
            if locked:
                connection.rollback()
                connection.execute(
                    text("SELECT pg_advisory_unlock(:key)"), {"key": MIGRATION_LOCK_KEY}
                )
                connection.commit()
    engine.dispose()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
