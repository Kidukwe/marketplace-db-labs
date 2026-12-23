BEGIN;
-- Итоговый проект. Запускать только в новой пустой базе.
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


CREATE TABLE users (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name  TEXT NOT NULL,
    email      TEXT NOT NULL UNIQUE,
    phone      TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE sellers (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL UNIQUE,
    store_name  TEXT NOT NULL UNIQUE,
    description TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE categories (
    id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    parent_id BIGINT,
    name      TEXT NOT NULL UNIQUE,

    FOREIGN KEY (parent_id)
        REFERENCES categories(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CHECK (parent_id IS NULL OR parent_id <> id)
);

CREATE TABLE products (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seller_id   BIGINT NOT NULL,
    category_id BIGINT NOT NULL,
    title       TEXT NOT NULL,
    description TEXT,
    price       NUMERIC(12, 2) NOT NULL CHECK (price > 0),
    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (seller_id)
        REFERENCES sellers(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    FOREIGN KEY (category_id)
        REFERENCES categories(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE stock (
    product_id BIGINT PRIMARY KEY,
    quantity   INTEGER NOT NULL DEFAULT 0 CHECK (quantity >= 0),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (product_id)
        REFERENCES products(id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);
CREATE TABLE carts (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT
);

CREATE TABLE cart_items (
    cart_id    BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    quantity   INTEGER NOT NULL CHECK (quantity > 0),

    PRIMARY KEY (cart_id, product_id),

    FOREIGN KEY (cart_id)
        REFERENCES carts(id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT,

    FOREIGN KEY (product_id)
        REFERENCES products(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE addresses (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    city       TEXT NOT NULL,
    street     TEXT NOT NULL,
    house      TEXT NOT NULL,
    apartment  TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE orders (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    status     TEXT NOT NULL DEFAULT 'pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE order_items (
    order_id   BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    quantity   INTEGER NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(12, 2) NOT NULL CHECK (unit_price > 0),

    PRIMARY KEY (order_id, product_id),

    FOREIGN KEY (order_id)
        REFERENCES orders(id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT,

    FOREIGN KEY (product_id)
        REFERENCES products(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);
CREATE TABLE payments (
    id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id BIGINT NOT NULL UNIQUE,
    amount   NUMERIC(12, 2) NOT NULL CHECK (amount > 0),
    status   TEXT NOT NULL DEFAULT 'pending',
    paid_at  TIMESTAMPTZ,

    FOREIGN KEY (order_id)
        REFERENCES orders(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CHECK (status IN ('pending', 'completed', 'failed', 'refunded'))
);

CREATE TABLE reviews (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    score      SMALLINT NOT NULL CHECK (score BETWEEN 1 AND 5),
    comment    TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    FOREIGN KEY (user_id)
        REFERENCES users(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    FOREIGN KEY (product_id)
        REFERENCES products(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

CREATE TABLE deliveries (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id        BIGINT NOT NULL UNIQUE,
    address_id      BIGINT NOT NULL,
    delivery_status TEXT NOT NULL DEFAULT 'pending',
    delivery_date   TIMESTAMPTZ,

    FOREIGN KEY (order_id)
        REFERENCES orders(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    FOREIGN KEY (address_id)
        REFERENCES addresses(id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CHECK (
        delivery_status IN (
            'pending',
            'processing',
            'shipped',
            'delivered',
            'cancelled'
        )
    )
);

-- ЛР5. Расширения существующей схемы маркетплейса.
-- Выполнять целиком после ЛР1.

-- Отзывы не меняются, пока создаются триггер и исходные итоги.
LOCK TABLE public.reviews IN SHARE ROW EXCLUSIVE MODE;

-- Журнал сохраняет историю даже после удаления товара.
CREATE TABLE IF NOT EXISTS public.product_price_audit (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id BIGINT NOT NULL,
    old_price NUMERIC(12, 2) NOT NULL,
    new_price NUMERIC(12, 2) NOT NULL,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    changed_by NAME NOT NULL DEFAULT current_user
);

ALTER TABLE public.products
    ADD COLUMN IF NOT EXISTS rating_sum BIGINT NOT NULL DEFAULT 0
        CHECK (rating_sum >= 0),
    ADD COLUMN IF NOT EXISTS rating_count BIGINT NOT NULL DEFAULT 0
        CHECK (rating_count >= 0),
    ADD COLUMN IF NOT EXISTS rating NUMERIC(3, 2) GENERATED ALWAYS AS (
        round(rating_sum::numeric / NULLIF(rating_count, 0), 2)
    ) STORED;

-- В этой версии заказа одна позиция с произвольным количеством.
CREATE OR REPLACE FUNCTION public.place_order(
    p_user BIGINT, p_product BIGINT, p_qty INTEGER
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_id BIGINT;
    v_price NUMERIC(12, 2);
BEGIN
    IF p_user IS NULL OR p_product IS NULL OR p_qty IS NULL OR p_qty <= 0 THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Требуются покупатель, товар и положительное количество';
    END IF;

    SELECT price INTO v_price
    FROM public.products
    WHERE id = p_product AND is_active;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Активный товар % не найден', p_product
            USING ERRCODE = 'P5002';
    END IF;

    -- Проверка и списание под блокировкой одной строки склада.
    UPDATE public.stock
    SET quantity = quantity - p_qty, updated_at = clock_timestamp()
    WHERE product_id = p_product AND quantity >= p_qty;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Недостаточный остаток товара %', p_product
            USING ERRCODE = 'P5001';
    END IF;

    INSERT INTO public.orders (user_id)
    VALUES (p_user)
    RETURNING id INTO v_order_id;

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price)
    VALUES (v_order_id, p_product, p_qty, v_price);

    RETURN v_order_id;
END;
$$;

-- Период по времени создания заказа: нижняя граница включена, верхняя исключена.
CREATE OR REPLACE FUNCTION public.seller_revenue(
    p_seller BIGINT, p_from TIMESTAMPTZ, p_to TIMESTAMPTZ
)
RETURNS NUMERIC
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_revenue NUMERIC;
BEGIN
    IF p_seller IS NULL OR p_from IS NULL OR p_to IS NULL OR p_from >= p_to THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'Укажите продавца и корректные границы периода';
    END IF;

    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0) INTO v_revenue
    FROM public.orders AS o
    JOIN public.order_items AS oi ON oi.order_id = o.id
    JOIN public.products AS p ON p.id = oi.product_id
    JOIN public.payments AS pay ON pay.order_id = o.id
    WHERE p.seller_id = p_seller
      AND pay.status = 'completed'
      AND o.created_at >= p_from AND o.created_at < p_to;

    RETURN v_revenue;
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_product_price()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO public.product_price_audit (product_id, old_price, new_price)
    VALUES (NEW.id, OLD.price, NEW.price);
    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_lab05_audit_price
AFTER UPDATE OF price ON public.products
FOR EACH ROW
WHEN (OLD.price IS DISTINCT FROM NEW.price)
EXECUTE FUNCTION public.audit_product_price();

CREATE OR REPLACE FUNCTION public.update_product_rating()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_old_id BIGINT;
    v_new_id BIGINT;
    v_old_score INTEGER;
    v_new_score INTEGER;
    v_delta RECORD;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        v_old_id := OLD.product_id;
        v_old_score := OLD.score;
    END IF;
    IF TG_OP <> 'DELETE' THEN
        v_new_id := NEW.product_id;
        v_new_score := NEW.score;
    END IF;

    -- Изменение оценки в пределах товара сводится к одной разнице.
    -- При переносе отзыва оба товара обновляются в порядке id.
    FOR v_delta IN
        SELECT product_id, SUM(score_delta) AS score, SUM(count_delta) AS reviews
        FROM (VALUES (v_old_id, -v_old_score, -1),
                     (v_new_id,  v_new_score,  1)
        ) AS changes(product_id, score_delta, count_delta)
        WHERE product_id IS NOT NULL
        GROUP BY product_id
        HAVING SUM(score_delta) <> 0 OR SUM(count_delta) <> 0
        ORDER BY product_id
    LOOP
        UPDATE public.products
        SET rating_sum = rating_sum + v_delta.score,
            rating_count = rating_count + v_delta.reviews
        WHERE id = v_delta.product_id;
    END LOOP;

    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_lab05_update_rating
AFTER INSERT OR UPDATE OF score, product_id OR DELETE ON public.reviews
FOR EACH ROW EXECUTE FUNCTION public.update_product_rating();

-- Учитываем и отзывы, которые были добавлены до установки ЛР5.
WITH totals AS (
    SELECT product_id, SUM(score) AS rating_sum, COUNT(*) AS rating_count
    FROM public.reviews
    GROUP BY product_id
), expected AS (
    SELECT p.id, COALESCE(t.rating_sum, 0) AS rating_sum,
           COALESCE(t.rating_count, 0) AS rating_count
    FROM public.products AS p
    LEFT JOIN totals AS t ON t.product_id = p.id
)
UPDATE public.products AS p
SET rating_sum = e.rating_sum, rating_count = e.rating_count
FROM expected AS e
WHERE p.id = e.id
  AND (p.rating_sum, p.rating_count) IS DISTINCT FROM (e.rating_sum, e.rating_count);


-- Ограничения итогового проекта поверх базовой схемы.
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


-- ЛР3. Два обычных представления. Таблицы и строки ЛР1–ЛР2 сохраняются.
-- Повторный запуск обновляет определения только этих представлений ЛР3.

-- V01. Каталог с названием категории и магазина.
CREATE OR REPLACE VIEW public.lr3_product_catalog AS
SELECT p.id AS product_id, p.title, p.price, p.is_active,
       c.id AS category_id, c.name AS category,
       s.id AS seller_id, s.store_name AS seller
FROM public.products AS p
JOIN public.categories AS c ON c.id = p.category_id
JOIN public.sellers AS s ON s.id = p.seller_id;

-- V02. Продавцы, включая тех, у кого нет товаров или оплаченных продаж.
-- Две независимые агрегации предотвращают размножение количества товаров
-- при соединении с несколькими позициями заказов.
CREATE OR REPLACE VIEW public.lr3_seller_report AS
WITH product_totals AS (
    SELECT seller_id, COUNT(*) AS products_count
    FROM public.products
    GROUP BY seller_id
), paid_sales AS (
    SELECT p.seller_id, COUNT(DISTINCT oi.order_id) AS paid_orders_count,
           SUM(oi.quantity) AS units_sold,
           SUM(oi.quantity * oi.unit_price) AS paid_sales_amount
    FROM public.order_items AS oi
    JOIN public.products AS p ON p.id = oi.product_id
    WHERE EXISTS (
        SELECT 1 FROM public.payments AS pay
        WHERE pay.order_id = oi.order_id AND pay.status = 'completed'
    )
    GROUP BY p.seller_id
)
SELECT s.id AS seller_id, s.store_name,
       COALESCE(pt.products_count, 0::bigint) AS products_count,
       COALESCE(ps.paid_orders_count, 0::bigint) AS paid_orders_count,
       COALESCE(ps.units_sold, 0::bigint) AS units_sold,
       COALESCE(ps.paid_sales_amount, 0::numeric) AS paid_sales_amount
FROM public.sellers AS s
LEFT JOIN product_totals AS pt ON pt.seller_id = s.id
LEFT JOIN paid_sales AS ps ON ps.seller_id = s.id;


-- Индексы для реальной таблицы; имена ЛР6 не затрагивают чужие индексы.
CREATE INDEX IF NOT EXISTS lr6_price_id ON public.products (price DESC, id ASC);
CREATE INDEX IF NOT EXISTS lr6_category_price ON public.products (category_id, price);
CREATE INDEX IF NOT EXISTS lr6_attributes_gin ON public.products USING GIN (attributes);
ANALYZE public.products;
INSERT INTO users (full_name, email, phone)
VALUES
    ('Иван Продавцов', 'seller@example.com', '+79990000001'),
    ('Анна Покупатель', 'buyer@example.com', '+79990000002');

INSERT INTO sellers (user_id, store_name, description)
VALUES
    (1, 'Tech Store', 'Магазин электроники');

INSERT INTO categories (parent_id, name)
VALUES
    (NULL, 'Электроника'),
    (1, 'Смартфоны');

INSERT INTO products (seller_id, category_id, title, description, price)
VALUES
    (1, 2, 'Smartphone X', 'Тестовый смартфон', 59990.00);

INSERT INTO stock (product_id, quantity)
VALUES
    (1, 25);

INSERT INTO carts (user_id)
VALUES
    (2);

INSERT INTO cart_items (cart_id, product_id, quantity)
VALUES
    (1, 1, 2);

INSERT INTO addresses (user_id, city, street, house, apartment)
VALUES
    (2, 'Москва', 'Тверская', '10', '15');

INSERT INTO orders (user_id, status, created_at)
VALUES (2, 'paid', TIMESTAMPTZ '2026-09-01 08:00:00+03');

INSERT INTO order_items (order_id, product_id, quantity, unit_price)
VALUES
    (1, 1, 1, 59990.00);

INSERT INTO payments (order_id, amount, status, paid_at)
VALUES
    (1, 59990.00, 'completed', TIMESTAMPTZ '2026-09-01 08:05:00+03');

INSERT INTO deliveries (order_id, address_id, delivery_status)
VALUES
    (1, 1, 'processing');

INSERT INTO reviews (user_id, product_id, score, comment)
VALUES
    (2, 1, 4, 'Хороший смартфон'),
    (2, 1, 5, 'После обновления стал работать лучше');

-- ЛР2. Только наполнение таблиц public, созданных в лабораторной №1.
-- Выполнять целиком. Существующие строки сохраняются.
-- Данные ЛР2 отмечены префиксом «ЛР2» и отдельными email.
-- При ошибке выполнить ROLLBACK перед повторным запуском.

-- 1. Два учебных пользователя. Email — существующий уникальный ключ.
INSERT INTO public.users (full_name, email, created_at)
VALUES ('ЛР2 Продавец', 'seller@lr2.example.test', '2026-02-01 09:00:00+03'),
       ('ЛР2 Покупатель', 'buyer@lr2.example.test', '2026-02-01 09:00:00+03')
ON CONFLICT (email) DO NOTHING;

INSERT INTO public.sellers (user_id, store_name, description, created_at)
SELECT id, 'ЛР2 Магазин', 'Магазин для тестовых данных лабораторной №2',
       TIMESTAMPTZ '2026-02-01 09:00:00+03'
FROM public.users WHERE email = 'seller@lr2.example.test'
ON CONFLICT (user_id) DO NOTHING;

-- Категории дополняют существующие; таблица categories не пересоздаётся.
INSERT INTO public.categories (name) VALUES ('ЛР2: Каталог')
ON CONFLICT (name) DO NOTHING;

INSERT INTO public.categories (parent_id, name)
SELECT root.id, 'ЛР2: ' || g.name
FROM public.categories AS root
CROSS JOIN (VALUES ('Смартфоны'), ('Ноутбуки'), ('Книги'), ('Одежда'), ('Аксессуары')) AS g(name)
WHERE root.name = 'ЛР2: Каталог'
ON CONFLICT (name) DO NOTHING;

-- 2. 1200 товаров. Формулы не опираются на значения IDENTITY.
-- Проверка названия предотвращает повторное добавление учебной партии.
-- Схема допускает одинаковые названия вообще: префикс ЛР2 зарезервирован
-- для этой партии; запуск последовательный, без параллельного наполнения.
INSERT INTO public.products
    (seller_id, category_id, title, price, is_active, description, created_at)
SELECT s.id, c.id,
       'ЛР2 ' || (ARRAY['Смартфон', 'Ноутбук', 'Книга', 'Куртка', 'Чехол'])[n % 5 + 1] || ' №' || n,
       (500 + (n % 100) * 500)::numeric(12, 2),
       n % 4 <> 0,
       CASE WHEN n % 7 = 0 THEN NULL ELSE 'ЛР2 Описание товара №' || n END,
       TIMESTAMPTZ '2026-03-01 09:00:00+03' + n * INTERVAL '1 minute'
FROM generate_series(0, 1199) AS g(n)
JOIN public.sellers AS s ON s.store_name = 'ЛР2 Магазин'
JOIN public.categories AS c
    ON c.name = 'ЛР2: ' || (ARRAY['Смартфоны', 'Ноутбуки', 'Книги', 'Одежда', 'Аксессуары'])[n % 5 + 1]
WHERE NOT EXISTS (
    SELECT 1 FROM public.products AS p
    WHERE p.title = 'ЛР2 ' || (ARRAY['Смартфон', 'Ноутбук', 'Книга', 'Куртка', 'Чехол'])[n % 5 + 1] || ' №' || n
);

-- Добавляем недостающие остатки и для ранее добавленных вручную товаров.
-- Уже существующие остатки не изменяются.
INSERT INTO public.stock (product_id, quantity, updated_at)
SELECT id, (id * 7) % 101, TIMESTAMPTZ '2026-10-01 09:00:00+03'
FROM public.products AS p
WHERE NOT EXISTS (SELECT 1 FROM public.stock AS s WHERE s.product_id = p.id);

-- 3. Корзина и адрес учебного покупателя.
INSERT INTO public.carts (user_id, created_at)
SELECT id, TIMESTAMPTZ '2026-03-01 09:00:00+03'
FROM public.users WHERE email = 'buyer@lr2.example.test'
ON CONFLICT (user_id) DO NOTHING;

INSERT INTO public.cart_items (cart_id, product_id, quantity)
SELECT c.id, p.id, 1
FROM public.carts AS c
JOIN public.users AS u ON u.id = c.user_id
CROSS JOIN public.products AS p
WHERE u.email = 'buyer@lr2.example.test'
  AND p.title IN ('ЛР2 Смартфон №0', 'ЛР2 Ноутбук №1', 'ЛР2 Книга №2')
ON CONFLICT (cart_id, product_id) DO NOTHING;

INSERT INTO public.addresses (user_id, city, street, house, apartment, created_at)
SELECT u.id, 'Москва', 'Учебная ЛР2', '10', '15',
       TIMESTAMPTZ '2026-03-01 09:00:00+03'
FROM public.users AS u
WHERE u.email = 'buyer@lr2.example.test'
  AND NOT EXISTS (
      SELECT 1 FROM public.addresses AS a
      WHERE a.user_id = u.id AND a.street = 'Учебная ЛР2' AND a.house = '10'
  );

-- 4. 1200 заказов и связанные данные.
-- DO — вспомогательный блок генератора, не функция и не новая таблица.
-- В цикле работаем с фактическими ID. RETURNING получает ID нового заказа.
-- Для повторного запуска заказ узнаём по учебному покупателю и фиксированной дате.
DO $$
DECLARE
    n integer;
    k integer;
    product_number integer;
    buyer_id bigint;
    address_key bigint;
    order_key bigint;
    product_key bigint;
    first_product_key bigint;
    product_price numeric(12, 2);
    order_date timestamptz;
    order_status text;
BEGIN
    SELECT id INTO STRICT buyer_id FROM public.users WHERE email = 'buyer@lr2.example.test';
    SELECT id INTO STRICT address_key FROM public.addresses
    WHERE user_id = buyer_id AND street = 'Учебная ЛР2' AND house = '10';

    FOR n IN 0..1199 LOOP
        order_date := TIMESTAMPTZ '2026-09-01 09:00:00+03' + n * INTERVAL '30 minutes';
        order_status := (ARRAY['pending', 'paid', 'shipped', 'delivered'])[n % 4 + 1];
        SELECT id INTO order_key FROM public.orders
        WHERE user_id = buyer_id AND created_at = order_date;
        IF NOT FOUND THEN
            INSERT INTO public.orders (user_id, status, created_at)
            VALUES (buyer_id, order_status, order_date)
            RETURNING id INTO order_key;
        END IF;

        FOR k IN 0..1 LOOP
            product_number := (n * 2 + k) % 1200;
            SELECT id, price INTO STRICT product_key, product_price
            FROM public.products
            WHERE title = 'ЛР2 ' || (ARRAY['Смартфон', 'Ноутбук', 'Книга', 'Куртка', 'Чехол'])[product_number % 5 + 1]
                          || ' №' || product_number;
            IF k = 0 THEN first_product_key := product_key; END IF;
            INSERT INTO public.order_items (order_id, product_id, quantity, unit_price)
            VALUES (order_key, product_key, k + 1, product_price)
            ON CONFLICT (order_id, product_id) DO NOTHING;
        END LOOP;

        IF order_status <> 'pending' THEN
            INSERT INTO public.payments (order_id, amount, status, paid_at)
            SELECT order_key, SUM(quantity * unit_price), 'completed', order_date + INTERVAL '5 minutes'
            FROM public.order_items WHERE order_id = order_key
            ON CONFLICT (order_id) DO NOTHING;
        END IF;

        IF order_status IN ('shipped', 'delivered') THEN
            INSERT INTO public.deliveries (order_id, address_id, delivery_status, delivery_date)
            VALUES (order_key, address_key, order_status, order_date + INTERVAL '3 days')
            ON CONFLICT (order_id) DO NOTHING;
        END IF;

        IF order_status = 'delivered' THEN
            INSERT INTO public.reviews (user_id, product_id, score, comment, created_at)
            SELECT buyer_id, first_product_key, 1 + n % 5,
                   'ЛР2 Отзыв о заказе №' || n, order_date + INTERVAL '4 days'
            WHERE NOT EXISTS (
                SELECT 1 FROM public.reviews
                WHERE user_id = buyer_id AND comment = 'ЛР2 Отзыв о заказе №' || n
            );
        END IF;
    END LOOP;
END $$;


-- ЛР6. После ЛР1 и наполнения ЛР2. Существующие характеристики сохраняются.
ALTER TABLE public.products
    ADD COLUMN IF NOT EXISTS attributes JSONB NOT NULL DEFAULT '{}'::jsonb;
UPDATE public.products AS p
SET attributes = CASE
    WHEN c.name ILIKE '%смартфон%' THEN
        '{"color":"black","memory_gb":128,"screen":{"inches":6.1}}'::jsonb
    WHEN c.name ILIKE '%книг%' THEN
        '{"language":"ru","pages":320,"cover":"hard"}'::jsonb
    WHEN c.name ILIKE '%ноутбук%' THEN
        '{"color":"silver","ram_gb":16,"storage_gb":512}'::jsonb
    ELSE '{"color":"black","weight_g":180}'::jsonb END
FROM public.categories AS c
WHERE p.category_id = c.id AND p.attributes = '{}'::jsonb;

ANALYZE;
-- Проверка согласованности и полноты загруженного проекта.
DO $$
BEGIN
    IF (SELECT count(*) FROM public.products) <> 1201
       OR (SELECT count(*) FROM public.orders) <> 1201
       OR (SELECT count(*) FROM public.order_items) <> 2401
       OR (SELECT count(*) FROM public.payments WHERE status = 'completed') <> 901
       OR (SELECT count(*) FROM public.reviews) <> 302 THEN
        RAISE EXCEPTION 'Не полностью загружено исходное наполнение';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.products p
        LEFT JOIN public.stock s ON s.product_id = p.id
        WHERE s.product_id IS NULL OR p.attributes = '{}'::jsonb
    ) OR EXISTS (
        SELECT 1 FROM public.orders o
        WHERE NOT EXISTS (SELECT 1 FROM public.order_items i WHERE i.order_id = o.id)
    ) THEN
        RAISE EXCEPTION 'Отсутствуют остатки, характеристики или позиции заказа';
    END IF;

    -- Сверка межтабличных правил на демонстрационном наборе.
    IF EXISTS (
        SELECT 1 FROM public.payments pay
        JOIN public.orders o ON o.id = pay.order_id
        WHERE pay.status = 'completed'
          AND (o.status NOT IN ('paid', 'shipped', 'delivered')
               OR pay.paid_at IS NULL
               OR pay.amount IS DISTINCT FROM (
                   SELECT SUM(i.quantity * i.unit_price)
                   FROM public.order_items i WHERE i.order_id = o.id
               ))
    ) OR EXISTS (
        SELECT 1 FROM public.deliveries d
        JOIN public.orders o ON o.id = d.order_id
        JOIN public.addresses a ON a.id = d.address_id
        WHERE o.user_id <> a.user_id
    ) THEN
        RAISE EXCEPTION 'Несогласованные платёж или адрес доставки';
    END IF;

    IF EXISTS (
        SELECT p.id FROM public.products p
        LEFT JOIN public.reviews r ON r.product_id = p.id
        GROUP BY p.id
        HAVING (p.rating_sum, p.rating_count, p.rating)
               IS DISTINCT FROM (COALESCE(SUM(r.score), 0), COUNT(r.id), ROUND(AVG(r.score), 2))
    ) THEN
        RAISE EXCEPTION 'Расхождение рейтинга и отзывов';
    END IF;

    IF (SELECT COUNT(*) FROM public.lr3_product_catalog) <> 1201
       OR (SELECT COUNT(*) FROM public.lr3_seller_report)
            <> (SELECT COUNT(*) FROM public.sellers)
       OR (SELECT SUM(paid_sales_amount) FROM public.lr3_seller_report)
            IS DISTINCT FROM 68909990.00::numeric
       OR (SELECT SUM(public.seller_revenue(id, '2026-09-01 00:00:00+03', '2026-10-01 00:00:00+03'))
           FROM public.sellers) IS DISTINCT FROM 68909990.00::numeric THEN
        RAISE EXCEPTION 'Отчёты и функция выручки не совпали с исходными данными';
    END IF;
    RAISE NOTICE 'Итоговый проект: данные и отчёты согласованы';
END;
$$;
COMMIT;
