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
COMMIT;
