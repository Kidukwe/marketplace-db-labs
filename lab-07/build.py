"""Сборка воспроизводимых SQL-файлов итогового проекта из ЛР1–ЛР6."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LAB = ROOT / "lab-07"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8").strip()


def body(sql):
    """Убираем только внешние транзакционные границы исходного скрипта."""
    return "\n".join(line for line in sql.splitlines()
                     if line.strip() not in ("BEGIN;", "COMMIT;"))


def write(name, sql):
    (LAB / name).write_text(sql.strip() + "\n", encoding="utf-8")


base = read("lab-01/schema.sql")
base = base[base.index("CREATE TABLE users"):]

server = body(read("lab-05/install.sql"))
# Первичная инициализация рейтинга выполняется триггером при загрузке отзывов.
# Оставляем существующую backfill-логику: на пустых таблицах она ничего не меняет.
views = body(read("lab-03/views.sql").split("-- Q10.")[0].strip())

guard = """-- Итоговый проект. Запускать только в новой пустой базе.
-- Никаких DROP SCHEMA или TRUNCATE рабочих таблиц.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind IN ('r','p','v','m','f','S')
    ) OR EXISTS (
        SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
    ) THEN
        RAISE EXCEPTION 'ЛР7 требует пустую схему public в отдельной базе';
    END IF;
END;
$$;
SET LOCAL search_path = public, pg_catalog;
"""
extensions = """-- Ограничения итогового проекта поверх базовой схемы.
ALTER TABLE public.orders ADD CONSTRAINT orders_status_check
    CHECK (status IN ('pending', 'paid', 'shipped', 'delivered', 'cancelled'));
ALTER TABLE public.products
    ADD COLUMN attributes JSONB NOT NULL DEFAULT '{}'::jsonb,
    ADD CONSTRAINT products_attributes_object
        CHECK (jsonb_typeof(attributes) = 'object'),
    ADD CONSTRAINT products_rating_consistent
        CHECK (rating_sum >= rating_count AND rating_sum <= 5 * rating_count);
ALTER TABLE public.product_price_audit
    ADD CONSTRAINT audit_price_change_check
        CHECK (old_price > 0 AND new_price > 0 AND old_price <> new_price);
"""
# Относится к содержимому схемы, не требует данных.
indexes = read("lab-06/indexes.sql")
schema_body = "\n\n".join([guard, base, server, extensions, views, indexes])

seed1 = read("lab-01/seed.sql")
seed1 = seed1[seed1.index("INSERT INTO users"):]
# Согласуем статусы исходного заказа с completed-платежом и фиксируем дату
# для воспроизводимого дневного отчёта, независимо от дня запуска.
seed1 = seed1.replace(
    "INSERT INTO orders (user_id)\nVALUES\n    (2);",
    "INSERT INTO orders (user_id, status, created_at)\n"
    "VALUES (2, 'paid', TIMESTAMPTZ '2026-09-01 08:00:00+03');")
seed1 = seed1.replace("59990.00, 'completed', now()", "59990.00, 'completed', TIMESTAMPTZ '2026-09-01 08:05:00+03'")
seed2 = body(read("lab-02/seed.sql"))
attributes = body(read("lab-06/install.sql"))
seed_body = "\n\n".join([seed1, seed2, attributes, "ANALYZE;"])

write("schema.sql", "BEGIN;\n" + schema_body + "\nCOMMIT;")
write("seed.sql", "BEGIN;\nSET LOCAL search_path = public, pg_catalog;\n"
      + seed_body + "\nCOMMIT;")
# Один атомарный сценарий создания и наполнения. Даже при ошибке на
# проверке пустой схемы дальнейшие команды не могут изменить старую базу.
write("all.sql", "BEGIN;\n" + schema_body + "\n" + seed_body + "\n"
      + read("lab-07/check_data.sql") + "\nCOMMIT;")
