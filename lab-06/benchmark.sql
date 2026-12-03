-- Только объекты в собственной схеме lab06; таблицы public не заменяются.
-- Повторный запуск пересоздаёт только учебные таблицы этой работы.
CREATE SCHEMA IF NOT EXISTS lab06;
DROP TABLE IF EXISTS lab06.products, lab06.plans, lab06.insert_times,
                     lab06.insert_plain, lab06.insert_indexed;
CREATE TABLE lab06.products (
    id BIGINT PRIMARY KEY, seller_id BIGINT NOT NULL,
    category_id BIGINT NOT NULL, title TEXT NOT NULL,
    price NUMERIC(12,2) NOT NULL, is_active BOOLEAN NOT NULL,
    attributes JSONB NOT NULL
);
-- Фиксированный набор: 100000 строк, категории и продавцы из существующей базы.
INSERT INTO lab06.products
SELECT n, s.id, c.id, 'ЛР2 Товар №' || n,
       500 + (n % 10000) * 5, n % 4 <> 0,
       CASE WHEN c.name ILIKE '%книг%'
         THEN jsonb_build_object('pages', 100 + n % 500, 'language', 'ru')
         ELSE jsonb_build_object('color', CASE WHEN n % 20 = 0 THEN 'black' ELSE 'white' END,
                                'memory_gb', CASE WHEN n % 1000 = 0 THEN 1024 ELSE 128 END)
       END
FROM generate_series(1,100000) AS g(n)
CROSS JOIN LATERAL (
    SELECT id, name FROM public.categories ORDER BY id
    OFFSET (n % (SELECT COUNT(*) FROM public.categories)) LIMIT 1
) AS c
CROSS JOIN LATERAL (
    SELECT id FROM public.sellers ORDER BY id
    OFFSET (n % (SELECT COUNT(*) FROM public.sellers)) LIMIT 1
) AS s;
ANALYZE lab06.products;
CREATE TABLE lab06.plans (
    phase TEXT NOT NULL, query_name TEXT NOT NULL,
    run INTEGER NOT NULL, result_hash TEXT NOT NULL, plan JSONB NOT NULL,
    PRIMARY KEY (phase, query_name, run)
);
CREATE TABLE lab06.insert_times (
    variant TEXT NOT NULL, run INTEGER NOT NULL, elapsed_ms NUMERIC NOT NULL,
    PRIMARY KEY (variant, run)
);
-- Снимок EXPLAIN: один прогрев, затем 5 измерений. seqscan не выключается.
CREATE OR REPLACE FUNCTION lab06.capture(p_phase TEXT)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE q RECORD; j JSON; i INTEGER; h TEXT;
BEGIN
    FOR q IN SELECT * FROM (VALUES
      ('range', $q$SELECT id, title, price FROM lab06.products
        WHERE title LIKE 'ЛР2 %' AND price BETWEEN 1000 AND 2000
        ORDER BY price ASC, id ASC LIMIT 10$q$),
      ('top', $q$SELECT id, title, price FROM lab06.products
        WHERE title LIKE 'ЛР2 %' ORDER BY price DESC, id ASC LIMIT 10$q$),
      ('catalog', $q$SELECT p.title, c.name AS category, s.store_name AS seller
        FROM lab06.products p JOIN public.categories c ON c.id=p.category_id
        JOIN public.sellers s ON s.id=p.seller_id
        WHERE p.category_id=(SELECT MIN(id) FROM public.categories)
          AND p.price BETWEEN 1000 AND 2000 ORDER BY p.id$q$),
      ('jsonb', $q$SELECT id, title FROM lab06.products
        WHERE attributes @> '{"memory_gb":1024}'::jsonb$q$)
    ) AS queries(name, sql_text)
    LOOP
      EXECUTE 'SELECT md5(COALESCE(string_agg(to_jsonb(r)::text, chr(10)
        ORDER BY to_jsonb(r)::text), ' || quote_literal('') || ')) FROM ('
        || q.sql_text || ') AS r' INTO h;
      FOR i IN 0..5 LOOP
        EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || q.sql_text INTO j;
        IF i > 0 THEN INSERT INTO lab06.plans VALUES (p_phase,q.name,i,h,j::jsonb); END IF;
      END LOOP;
    END LOOP;
END; $$;
SELECT lab06.capture('before');

-- Д3–Д4. Два B-tree под диапазон, упорядоченный LIMIT и каталог категории.
CREATE INDEX lr6_price_id ON lab06.products (price DESC, id ASC);
CREATE INDEX lr6_category_price ON lab06.products (category_id, price);
ANALYZE lab06.products;
SELECT lab06.capture('btree');

-- Д5. GIN jsonb_ops поддерживает @> и проверку наличия ключа ?.
CREATE INDEX lr6_attributes_gin ON lab06.products USING GIN (attributes);
ANALYZE lab06.products;
SELECT lab06.capture('gin');

-- Д6. Одинаковые WAL-журналируемые таблицы без FK, PK и триггеров.
-- Первая совсем без индексов, у второй два B-tree и GIN.
CREATE TABLE lab06.insert_plain
    (LIKE lab06.products INCLUDING DEFAULTS INCLUDING CONSTRAINTS);
CREATE TABLE lab06.insert_indexed
    (LIKE lab06.products INCLUDING DEFAULTS INCLUDING CONSTRAINTS);
CREATE INDEX lr6_insert_price ON lab06.insert_indexed (price DESC, id ASC);
CREATE INDEX lr6_insert_category ON lab06.insert_indexed (category_id, price);
CREATE INDEX lr6_insert_gin ON lab06.insert_indexed USING GIN (attributes);
DO $$
DECLARE i INTEGER; v TEXT; target TEXT; t TIMESTAMPTZ;
BEGIN
 FOR i IN 0..5 LOOP
   -- Меняем порядок, чтобы второй вариант не получал постоянное преимущество кеша.
   FOREACH v IN ARRAY CASE WHEN i % 2 = 0
      THEN ARRAY['plain','indexed'] ELSE ARRAY['indexed','plain'] END LOOP
     target := 'insert_' || v;
     EXECUTE format('TRUNCATE lab06.%I',target);
     t := clock_timestamp();
     EXECUTE format('INSERT INTO lab06.%I SELECT * FROM lab06.products',target);
     IF i > 0 THEN INSERT INTO lab06.insert_times
       VALUES (v,i,1000 * extract(epoch FROM clock_timestamp()-t)); END IF;
   END LOOP;
 END LOOP;
END; $$;
-- Время INSERT не включает COMMIT, построение индексов и TRUNCATE.
-- GIN fastupdate включён по умолчанию: отложенная очистка pending list сюда не входит.
SELECT phase, query_name,
       round(percentile_cont(0.5) WITHIN GROUP
          (ORDER BY (plan->0->>'Execution Time')::numeric)::numeric,3) AS median_ms
FROM lab06.plans GROUP BY phase, query_name ORDER BY query_name, phase;
SELECT variant, round(percentile_cont(0.5) WITHIN GROUP
    (ORDER BY elapsed_ms)::numeric,3) AS median_ms
FROM lab06.insert_times GROUP BY variant ORDER BY variant;
SELECT indexname, pg_size_pretty(pg_relation_size(format('%I.%I',schemaname,indexname)::regclass)) AS size
FROM pg_indexes WHERE schemaname='lab06' AND tablename='products';
