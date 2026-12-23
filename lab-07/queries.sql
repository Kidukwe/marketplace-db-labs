-- Итоговый набор запросов для защиты. Выполнять после all.sql.

-- Q01. Простая выборка и фильтрация активных товаров.
SELECT id, title, price
FROM public.products
WHERE is_active AND price BETWEEN 1000 AND 10000
ORDER BY price, id LIMIT 10;

-- Q02. Связанный каталог (три таблицы).
SELECT p.id, p.title, c.name AS category, s.store_name AS seller, p.price
FROM public.products p
JOIN public.categories c ON c.id = p.category_id
JOIN public.sellers s ON s.id = p.seller_id
ORDER BY p.id LIMIT 10;

-- Q03. Товары без отзывов.
SELECT p.id, p.title
FROM public.products p
LEFT JOIN public.reviews r ON r.product_id = p.id
WHERE r.id IS NULL
ORDER BY p.id LIMIT 10;

-- Q04. Агрегация с фильтрацией групп.
SELECT c.name, COUNT(*) AS products_count, ROUND(AVG(p.price), 2) AS avg_price
FROM public.products p
JOIN public.categories c ON c.id = p.category_id
GROUP BY c.id, c.name
HAVING COUNT(*) > 100
ORDER BY products_count DESC, c.id;

-- Q05. Подзапрос: товары дороже средней цены.
SELECT id, title, price
FROM public.products
WHERE price > (SELECT AVG(price) FROM public.products)
ORDER BY price DESC, id LIMIT 10;

-- Q06. CTE: выручка по продавцам в оплаченных заказах.
WITH paid_items AS (
    SELECT p.seller_id, i.order_id, i.quantity, i.unit_price
    FROM public.order_items i
    JOIN public.products p ON p.id = i.product_id
    JOIN public.payments pay ON pay.order_id = i.order_id
    WHERE pay.status = 'completed'
)
SELECT s.store_name, COUNT(DISTINCT i.order_id) AS paid_orders,
       SUM(i.quantity * i.unit_price) AS revenue
FROM paid_items i
JOIN public.sellers s ON s.id = i.seller_id
GROUP BY s.id, s.store_name
ORDER BY revenue DESC, s.id;

-- Q07. ROW_NUMBER и CTE: топ-3 внутри каждой категории.
WITH ranked AS (
    SELECT id, title, category_id, price,
           ROW_NUMBER() OVER (PARTITION BY category_id ORDER BY price DESC, id) AS rn
    FROM public.products
)
SELECT c.name, r.title, r.price, r.rn
FROM ranked r JOIN public.categories c ON c.id = r.category_id
WHERE rn <= 3
ORDER BY r.category_id, r.rn;

-- Q08. Нарастающая выручка по дням с заполнением календарных пропусков.
WITH day_sales AS (
    SELECT (o.created_at AT TIME ZONE 'Europe/Moscow')::date AS day,
           SUM(i.quantity * i.unit_price) AS revenue
    FROM public.orders o
    JOIN public.order_items i ON i.order_id = o.id
    JOIN public.payments pay ON pay.order_id = o.id
    WHERE pay.status = 'completed'
    GROUP BY 1
), calendar AS (
    SELECT g.day::date AS day
    FROM generate_series((SELECT MIN(day)::timestamp FROM day_sales),
                         (SELECT MAX(day)::timestamp FROM day_sales),
                         INTERVAL '1 day') AS g(day)
), daily AS (
    SELECT c.day, COALESCE(s.revenue, 0) AS revenue
    FROM calendar c LEFT JOIN day_sales s ON s.day = c.day
)
SELECT day, revenue, LAG(revenue) OVER (ORDER BY day) AS prev_revenue,
       SUM(revenue) OVER (ORDER BY day ROWS UNBOUNDED PRECEDING) AS running_total
FROM daily ORDER BY day;

-- Q09. Аналитические представления.
SELECT * FROM public.lr3_product_catalog WHERE is_active
ORDER BY price DESC, product_id LIMIT 10;
SELECT * FROM public.lr3_seller_report ORDER BY paid_sales_amount DESC, seller_id;

-- Q10. Характеристики JSONB.
SELECT title, attributes -> 'screen' AS screen_json,
       attributes ->> 'memory_gb' AS memory_text
FROM public.products WHERE attributes @> '{"memory_gb":128}'::jsonb
ORDER BY id LIMIT 10;

-- Q11. Серверная функция: выручка за сентябрь 2026 года.
SELECT store_name, public.seller_revenue(id,
    '2026-09-01 00:00:00+03', '2026-10-01 00:00:00+03') AS revenue
FROM public.sellers ORDER BY revenue DESC, id;

-- Q12. Рейтинг и остаток для карточки товара.
SELECT p.title, p.rating, p.rating_count, s.quantity
FROM public.products p JOIN public.stock s ON s.product_id = p.id
WHERE p.rating IS NOT NULL
ORDER BY p.rating DESC, p.id LIMIT 10;
