-- Як відповісти (19.11): необов'язкове поле аркуша відгуку — @telegram чи пошта, лише якщо людина сама вписала.
ALTER TABLE feedback ADD COLUMN contact TEXT;
