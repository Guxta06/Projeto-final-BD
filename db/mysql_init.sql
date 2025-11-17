-- ============================================================
-- Contém: schema, tabelas, índices, views, triggers, procs,
-- funções de geração de ID, usuários com privilégios mínimos.
-- ============================================================

-- 0) Criar o schema
CREATE DATABASE IF NOT EXISTS eventmanager CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE eventmanager;

-- 1) Função de geração de ID (sem AUTO_INCREMENT) - fn_generate_id
--    Justificativa: evita sequência previsível, adequado a ambientes distribuídos.
-- ------------------------------------------------------------
DELIMITER $$
CREATE FUNCTION fn_generate_id(p_prefix VARCHAR(10))
RETURNS VARCHAR(100)
DETERMINISTIC
BEGIN
  DECLARE v_ts VARCHAR(20);
  DECLARE v_rand VARCHAR(6);
  SET v_ts = DATE_FORMAT(UTC_TIMESTAMP(), '%Y%m%d%H%i%S');
  SET v_rand = LPAD(FLOOR(RAND() * 9999), 4, '0');
  RETURN CONCAT(UPPER(p_prefix), '_', v_ts, '_', v_rand);
END$$
DELIMITER ;

-- ------------------------------------------------------------
-- 2) Tabelas principais
-- ------------------------------------------------------------
-- 2.1 grupos_usuarios
CREATE TABLE IF NOT EXISTS grupos_usuarios (
  id VARCHAR(50) PRIMARY KEY,
  nome VARCHAR(50) NOT NULL UNIQUE,
  descricao VARCHAR(255),
  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 2.2 usuarios
CREATE TABLE IF NOT EXISTS usuarios (
  id VARCHAR(50) PRIMARY KEY,
  nome VARCHAR(120) NOT NULL,
  email VARCHAR(180) NOT NULL UNIQUE,
  senha_hash VARCHAR(255) NOT NULL,
  grupo_id VARCHAR(50) NOT NULL,
  ativo TINYINT(1) NOT NULL DEFAULT 1,
  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (grupo_id) REFERENCES grupos_usuarios (id)
    ON UPDATE CASCADE
    ON DELETE RESTRICT
) ENGINE=InnoDB;

-- 2.3 estoque
CREATE TABLE IF NOT EXISTS estoque (
  id VARCHAR(100) PRIMARY KEY,
  nome VARCHAR(150) NOT NULL,
  descricao TEXT NULL,
  quantidade INT NOT NULL DEFAULT 0,
  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  atualizado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 2.4 evento
CREATE TABLE IF NOT EXISTS evento (
  id VARCHAR(100) PRIMARY KEY,
  titulo VARCHAR(200) NOT NULL,
  descricao TEXT NULL,
  dataEvento DATETIME NOT NULL,
  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 2.5 estoque_audit (uso de AUTO_INCREMENT justificado)
-- Justificativa: logs sequenciais com chave numérica são compactos e eficientes para append-heavy workloads.
CREATE TABLE IF NOT EXISTS estoque_audit (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  estoque_id VARCHAR(100) NOT NULL,
  operacao ENUM('INSERT','UPDATE','DELETE') NOT NULL,
  usuario_id VARCHAR(50) NULL,
  antes JSON NULL,
  depois JSON NULL,
  delta INT NULL,
  criado_em TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_audit_estoque_criado (estoque_id, criado_em)
) ENGINE=InnoDB;

-- ------------------------------------------------------------
-- 3) Gatilhos (TRIGGERS) mínimos exigidos (e mais um BEFORE INSERT para geração de ID)
--    Triggers são "fallback" para auditoria e garantias de integridade
-- ------------------------------------------------------------
DELIMITER $$

-- 3.1 BEFORE INSERT ON usuarios -> gerar ID se não fornecido
CREATE TRIGGER trg_usuarios_before_insert
BEFORE INSERT ON usuarios
FOR EACH ROW
BEGIN
  IF NEW.id IS NULL OR NEW.id = '' THEN
    SET NEW.id = fn_generate_id('USR');
  END IF;
END$$

-- 3.2 BEFORE INSERT ON estoque -> gerar ID se não fornecido
CREATE TRIGGER trg_estoque_before_insert
BEFORE INSERT ON estoque
FOR EACH ROW
BEGIN
  IF NEW.id IS NULL OR NEW.id = '' THEN
    SET NEW.id = fn_generate_id('EST');
  END IF;
END$$

-- 3.3 BEFORE INSERT ON evento -> gerar ID se não fornecido
CREATE TRIGGER trg_evento_before_insert
BEFORE INSERT ON evento
FOR EACH ROW
BEGIN
  IF NEW.id IS NULL OR NEW.id = '' THEN
    SET NEW.id = fn_generate_id('EVT');
  END IF;
END$$

-- 3.4 BEFORE UPDATE ON estoque -> impede quantidade negativa
CREATE TRIGGER trg_estoque_before_update
BEFORE UPDATE ON estoque
FOR EACH ROW
BEGIN
  IF NEW.quantidade < 0 THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Quantidade nao pode ser negativa';
  END IF;
END$$

-- 3.5 AFTER UPDATE ON estoque -> grava auditoria relacional (fallback)
CREATE TRIGGER trg_estoque_after_update
AFTER UPDATE ON estoque
FOR EACH ROW
BEGIN
  DECLARE d INT;
  SET d = NEW.quantidade - OLD.quantidade;
  INSERT INTO estoque_audit (estoque_id, operacao, usuario_id, antes, depois, delta)
  VALUES (NEW.id, 'UPDATE', NULL,
          JSON_OBJECT('id', OLD.id, 'nome', OLD.nome, 'quantidade', OLD.quantidade, 'descricao', IFNULL(OLD.descricao, '')),
          JSON_OBJECT('id', NEW.id, 'nome', NEW.nome, 'quantidade', NEW.quantidade, 'descricao', IFNULL(NEW.descricao, '')),
          d);
END$$

-- 3.6 AFTER INSERT ON estoque -> grava auditoria relacional (fallback)
CREATE TRIGGER trg_estoque_after_insert
AFTER INSERT ON estoque
FOR EACH ROW
BEGIN
  INSERT INTO estoque_audit (estoque_id, operacao, usuario_id, antes, depois, delta)
  VALUES (NEW.id, 'INSERT', NULL, NULL,
          JSON_OBJECT('id', NEW.id, 'nome', NEW.nome, 'quantidade', NEW.quantidade, 'descricao', IFNULL(NEW.descricao, '')),
          NEW.quantidade);
END$$

-- 3.7 AFTER DELETE ON estoque -> grava auditoria relacional (fallback)
CREATE TRIGGER trg_estoque_after_delete
AFTER DELETE ON estoque
FOR EACH ROW
BEGIN
  INSERT INTO estoque_audit (estoque_id, operacao, usuario_id, antes, depois, delta)
  VALUES (OLD.id, 'DELETE', NULL,
          JSON_OBJECT('id', OLD.id, 'nome', OLD.nome, 'quantidade', OLD.quantidade, 'descricao', IFNULL(OLD.descricao, '')),
          NULL,
          NULL);
END$$

DELIMITER ;

-- ------------------------------------------------------------
-- 4) Views (mínimo 2)
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW vw_estoque_disponivel AS
SELECT id, nome, descricao, quantidade
FROM estoque
WHERE quantidade > 0;

CREATE OR REPLACE VIEW vw_estoque_resumo AS
SELECT
  COUNT(*) AS total_itens,
  SUM(quantidade) AS total_unidades,
  SUM(CASE WHEN quantidade = 0 THEN 1 ELSE 0 END) AS itens_zerados
FROM estoque;

CREATE OR REPLACE VIEW vw_eventos_futuros AS
SELECT id, titulo, descricao, dataEvento
FROM evento
WHERE dataEvento >= CURDATE()
ORDER BY dataEvento;

CREATE OR REPLACE VIEW vw_usuarios_por_grupo AS
SELECT u.id AS usuario_id, u.nome, u.email, g.id AS grupo_id, g.nome AS grupo_nome
FROM usuarios u
LEFT JOIN grupos_usuarios g ON u.grupo_id = g.id;

-- ------------------------------------------------------------
-- 5) Procedures / Functions
--    - sp_ajustar_quantidade  : ajusta estoque de forma atômica (FOR UPDATE)
--    - fn_generate_id         : já criado no topo
-- ------------------------------------------------------------
DELIMITER $$

CREATE PROCEDURE sp_ajustar_quantidade(IN p_id VARCHAR(100), IN p_delta INT)
BEGIN
  DECLARE v_q INT;
  START TRANSACTION;
    SELECT quantidade INTO v_q FROM estoque WHERE id = p_id FOR UPDATE;
    IF v_q IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Item nao encontrado';
    END IF;
    SET @new_q = v_q + p_delta;
    IF @new_q < 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantidade insuficiente';
    END IF;
    UPDATE estoque SET quantidade = @new_q WHERE id = p_id;
    INSERT INTO estoque_audit(estoque_id, operacao, usuario_id, antes, depois, delta)
    VALUES (p_id, 'UPDATE', NULL,
      JSON_OBJECT('quantidade', v_q),
      JSON_OBJECT('quantidade', @new_q),
      p_delta);
  COMMIT;
END$$

-- Exemplo de função utilitária (retorna novo ID curto - opcional)
CREATE FUNCTION fn_uuid_short()
RETURNS BIGINT
DETERMINISTIC
RETURN (UNIX_TIMESTAMP(UTC_TIMESTAMP()) * 1000) + FLOOR(RAND()*1000);

DELIMITER ;

-- ------------------------------------------------------------
-- 6) Índices 
-- ------------------------------------------------------------
CREATE UNIQUE INDEX ux_usuario_email ON usuarios (email);
CREATE INDEX ix_estoque_nome ON estoque (nome);
CREATE INDEX ix_evento_data ON evento (dataEvento);
-- idx_audit_estoque_criado já criado na tabela estoque_audit

-- ------------------------------------------------------------
-- 7) Seeds iniciais (grupos e usuário admin)
--    Observação: Senha deve ser hash BCrypt. Este hash corresponde à senha "admin123".
-- ------------------------------------------------------------
INSERT INTO grupos_usuarios (id, nome, descricao)
VALUES
  ('GRADM001', 'ADMIN', 'Administradores do sistema'),
  ('GRUSR001', 'USER', 'Usuarios comuns')
ON DUPLICATE KEY UPDATE nome = VALUES(nome);

-- Hash BCrypt para 'admin123' (substitua se quiser outra senha)
INSERT INTO usuarios (id, nome, email, senha_hash, grupo_id)
VALUES (
  fn_generate_id('USR'),
  'Normal User',
  'user@login.local',
  '$2b$10$9Qk0lPm3nVnBZqQ8GvG4UOlWdFdoB4f4c5LMME8pT/9M8WBcF2Xu6',
  'GRADM001'
);

-- ------------------------------------------------------------
-- 8) Usuários do banco e privilégios 
-- ------------------------------------------------------------
-- Cria usuário de aplicação com privilégios mínimos para CRUD e EXECUTE (procedures)
CREATE USER IF NOT EXISTS 'app_user'@'%' IDENTIFIED BY '123456';
GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON eventmanager.* TO 'app_user'@'%';

-- Usuario para relatórios (somente leitura)
CREATE USER IF NOT EXISTS 'report_user'@'localhost' IDENTIFIED BY '654321';
GRANT SELECT ON eventmanager.* TO 'report_user'@'localhost';

FLUSH PRIVILEGES;


