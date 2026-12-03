-- Индексы для реальной таблицы; имена ЛР6 не затрагивают чужие индексы.
CREATE INDEX IF NOT EXISTS lr6_price_id ON public.products (price DESC, id ASC);
CREATE INDEX IF NOT EXISTS lr6_category_price ON public.products (category_id, price);
CREATE INDEX IF NOT EXISTS lr6_attributes_gin ON public.products USING GIN (attributes);
ANALYZE public.products;
