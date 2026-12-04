-- Д1. -> оставляет тип JSONB, ->> возвращает текст.
SELECT p.title, c.name AS category,
       p.attributes -> 'color' AS color_json,
       p.attributes ->> 'color' AS color_text,
       p.attributes -> 'screen' ->> 'inches' AS screen_inches,
       p.attributes ->> 'pages' AS pages
FROM public.products AS p
JOIN public.categories AS c ON c.id = p.category_id
ORDER BY p.id LIMIT 15;

-- Д2. Вхождение типизированного фрагмента и наличие ключа.
SELECT id, title, attributes
FROM public.products
WHERE attributes @> '{"color":"black"}'::jsonb
ORDER BY id LIMIT 15;
SELECT id, title, (attributes ->> 'pages')::integer AS pages
FROM public.products WHERE attributes ? 'pages'
ORDER BY id LIMIT 15;
