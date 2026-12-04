DO $$
DECLARE n BIGINT; j JSONB; b BIGINT; a BIGINT;
BEGIN
 IF (SELECT count(*) FROM lab06.products) <> 100000 THEN
   RAISE EXCEPTION 'Неполный набор производительности'; END IF;
 IF (SELECT count(*) FROM lab06.plans) <> 60 THEN
   RAISE EXCEPTION 'Ожидалось 3 этапа * 4 запроса * 5 повторов'; END IF;
 IF EXISTS (SELECT query_name FROM lab06.plans GROUP BY query_name
   HAVING count(DISTINCT result_hash) <> 1) THEN
   RAISE EXCEPTION 'Индексы изменили результат SELECT'; END IF;
 IF (SELECT count(*) FROM pg_indexes WHERE schemaname='public'
   AND indexname IN ('lr6_price_id','lr6_category_price','lr6_attributes_gin')) <> 3 THEN
   RAISE EXCEPTION 'Не установлены индексы public'; END IF;
 IF (SELECT count(*) FROM lab06.insert_times) <> 10 THEN
   RAISE EXCEPTION 'Неполные измерения вставки'; END IF;
 IF (SELECT count(*) FROM pg_indexes WHERE schemaname='lab06'
   AND tablename='insert_plain') <> 0 OR
    (SELECT count(*) FROM pg_indexes WHERE schemaname='lab06'
   AND tablename='insert_indexed') <> 3 THEN
   RAISE EXCEPTION 'Неправильный состав индексов для сравнения INSERT'; END IF;
 IF EXISTS ((SELECT * FROM lab06.insert_plain EXCEPT SELECT * FROM lab06.insert_indexed)
    UNION ALL (SELECT * FROM lab06.insert_indexed EXCEPT SELECT * FROM lab06.insert_plain)) THEN
   RAISE EXCEPTION 'Вставлены разные данные'; END IF;
 IF NOT EXISTS (SELECT 1 FROM lab06.plans WHERE phase='gin' AND query_name='jsonb'
   AND jsonb_path_exists(plan, '$.**."Index Name" ? (@ == "lr6_attributes_gin")')) THEN
   RAISE EXCEPTION 'GIN не использован; проверьте статистику и селективность'; END IF;
 IF NOT EXISTS (SELECT 1 FROM lab06.plans WHERE phase='btree'
   AND jsonb_path_exists(plan, '$.**."Index Name" ? (@ == "lr6_price_id")')) THEN
   RAISE EXCEPTION 'B-tree не использован'; END IF;
 IF EXISTS (SELECT 1 FROM public.products WHERE jsonb_typeof(attributes) <> 'object') THEN
   RAISE EXCEPTION 'Характеристики должны быть объектами'; END IF;
 SELECT count(*) INTO a FROM lab06.products
 WHERE attributes @> '{"memory_gb":1024}'::jsonb;
 SELECT count(*) INTO b FROM lab06.products
 WHERE (attributes ->> 'memory_gb')::integer = 1024;
 IF a = 0 OR a <> b THEN RAISE EXCEPTION 'Не совпали способы поиска JSONB'; END IF;
 -- Наличие ключа, отсутствующее поле, разница JSON-числа и JSON-строки.
 IF ('{"n":1}'::jsonb -> 'n') <> '1'::jsonb
 OR ('{"n":1}'::jsonb ->> 'n') <> '1'
 OR ('{}'::jsonb -> 'missing') IS NOT NULL
 OR '{"n":1}'::jsonb @> '{"n":"1"}'::jsonb THEN
   RAISE EXCEPTION 'Нарушена семантика JSONB'; END IF;
 RAISE NOTICE 'Проверки лабораторной №6 пройдены';
END; $$;
