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
