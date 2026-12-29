-- Ensure the 'users' table exists
CREATE TABLE IF NOT EXISTS users
(
    id       UUID PRIMARY KEY,
    email    VARCHAR(255) UNIQUE NOT NULL,
    password VARCHAR(255)        NOT NULL,
    role     VARCHAR(50)         NOT NULL
);

-- Seed a well-known admin user (password: password123)
INSERT INTO users (id, email, password, role)
SELECT '223e4567-e89b-12d3-a456-426614174999',
       'testuser@test.com',
       '$2b$12$MeYxgp8YO7BgenaPnslLM.MptOcQvvMipTDbjsD4Mgbb2QkxvR1Ge',
       'ADMIN'
    WHERE NOT EXISTS (SELECT 1 FROM users WHERE email = 'testuser@test.com');
