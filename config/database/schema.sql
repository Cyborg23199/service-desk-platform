-- Service Desk Database Schema Definition

CREATE TABLE IF NOT EXISTS users (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    email VARCHAR(150) UNIQUE NOT NULL
);

CREATE TABLE IF NOT EXISTS incidents (
    id SERIAL PRIMARY KEY,
    title VARCHAR(200) NOT NULL,
    description TEXT NOT NULL,
    priority VARCHAR(20) NOT NULL CHECK (priority IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')) DEFAULT 'MEDIUM',
    status VARCHAR(20) NOT NULL CHECK (status IN ('OPEN', 'IN_PROGRESS', 'RESOLVED', 'CLOSED')) DEFAULT 'OPEN',
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS comments (
    id SERIAL PRIMARY KEY,
    incident_id INT NOT NULL REFERENCES incidents(id) ON DELETE CASCADE,
    user_id INT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    comment TEXT NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO users (id, name, email) VALUES
    (1, 'Alice Brown', 'alice.brown@servicedesk.local'),
    (2, 'John Evans', 'john.evans@servicedesk.local'),
    (3, 'Mark Smith', 'mark.smith@servicedesk.local')
ON CONFLICT (email) DO NOTHING;

SELECT setval('users_id_seq', COALESCE((SELECT MAX(id) FROM users), 1), (SELECT COUNT(*) > 0 FROM users));

INSERT INTO incidents (title, description, priority, status)
SELECT * FROM (VALUES
    ('VPN connection timeout for remote employees', 'Users report intermittent TLS handshake timeouts on EU gateway.', 'HIGH', 'OPEN'),
    ('Slow query response on reporting dashboard', 'PostgreSQL CPU spikes during morning analytics aggregation.', 'MEDIUM', 'IN_PROGRESS'),
    ('Printer offline on 3rd floor', 'Network printer fails to acquire DHCP lease after power outage.', 'LOW', 'RESOLVED')
) AS v(title, description, priority, status)
WHERE NOT EXISTS (SELECT 1 FROM incidents);