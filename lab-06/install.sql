-- ЛР6. После ЛР1 и наполнения ЛР2. Существующие характеристики сохраняются.
BEGIN;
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
COMMIT;
