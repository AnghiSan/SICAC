-- ============================================================================
-- FASE 3: PROGRAMACIÓN PL/SQL, TRIGGERS, AUDITORÍA Y MOTOR DE DETECCIÓN
-- Ejecutar conectado como: SICAC_OWNER (Con delimitador @@ en DBeaver)
-- ============================================================================

-- 1. FUNCIÓN HAVERSINE PARA DISTANCIA GEOGRÁFICA EN KM (Regla RD-05)
CREATE OR REPLACE FUNCTION fn_distancia_haversine (
    p_lat1 IN NUMBER, p_lon1 IN NUMBER,
    p_lat2 IN NUMBER, p_lon2 IN NUMBER
) RETURN NUMBER DETERMINISTIC IS
    c_radio_tierra CONSTANT NUMBER := 6371;
    c_pi           CONSTANT NUMBER := 3.141592653589793;
    v_dlat NUMBER;
    v_dlon NUMBER;
    v_a    NUMBER;
    v_c    NUMBER;
BEGIN
    IF p_lat1 IS NULL OR p_lon1 IS NULL OR p_lat2 IS NULL OR p_lon2 IS NULL THEN
        RETURN 0;
    END IF;
    v_dlat := (p_lat2 - p_lat1) * c_pi / 180;
    v_dlon := (p_lon2 - p_lon1) * c_pi / 180;
    v_a := SIN(v_dlat / 2) * SIN(v_dlat / 2) +
           COS(p_lat1 * c_pi / 180) * COS(p_lat2 * c_pi / 180) *
           SIN(v_dlon / 2) * SIN(v_dlon / 2);
    v_c := 2 * ATAN2(SQRT(v_a), SQRT(1 - v_a));
    RETURN ROUND(c_radio_tierra * v_c, 2);
END;
@@

-- 2. TRIGGER DE VALIDACIÓN DE CARGA Y ASIGNACIÓN DE SUBVENCIÓN (RN-01, RN-05, RN-06, RF-12)
CREATE OR REPLACE TRIGGER trg_carga_validacion_subv
BEFORE INSERT ON carga
FOR EACH ROW
DECLARE
    v_veh_estado   vehiculo.estado%TYPE;
    v_veh_comb     vehiculo.id_combustible%TYPE;
    v_per_estado   persona.estado%TYPE;
    v_sur_estado   surtidor.estado%TYPE;
    v_sur_comb     surtidor.id_combustible%TYPE;
    v_est_estado   estacion.estado%TYPE;
    v_id_subv      subvencion_combustible.id_subvencion%TYPE;
BEGIN
    SELECT estado, id_combustible INTO v_veh_estado, v_veh_comb
      FROM vehiculo WHERE id_vehiculo = :NEW.id_vehiculo;
    IF v_veh_estado <> 'ACTIVO' THEN
        RAISE_APPLICATION_ERROR(-20010, 'RN-06: El vehículo se encuentra ' || v_veh_estado || '. Carga rechazada.');
    END IF;

    SELECT estado INTO v_per_estado
      FROM persona WHERE id_persona = :NEW.id_persona;
    IF v_per_estado <> 'ACTIVO' THEN
        RAISE_APPLICATION_ERROR(-20011, 'RN-06: La persona se encuentra ' || v_per_estado || '. Carga rechazada.');
    END IF;

    SELECT s.estado, s.id_combustible, e.estado
      INTO v_sur_estado, v_sur_comb, v_est_estado
      FROM surtidor s
      JOIN estacion e ON e.id_estacion = s.id_estacion
     WHERE s.id_surtidor = :NEW.id_surtidor;

    IF v_est_estado <> 'ACTIVA' THEN
        RAISE_APPLICATION_ERROR(-20012, 'RN-06: La estación de servicio está ' || v_est_estado || '.');
    END IF;
    IF v_sur_estado <> 'OPERATIVO' THEN
        RAISE_APPLICATION_ERROR(-20013, 'RN-06: El surtidor seleccionado está ' || v_sur_estado || '.');
    END IF;

    IF v_veh_comb <> v_sur_comb THEN
        RAISE_APPLICATION_ERROR(-20014, 'RN-05: El combustible del surtidor no coincide con el tipo de combustible del vehículo.');
    END IF;

    IF :NEW.id_subvencion IS NULL THEN
        BEGIN
            SELECT id_subvencion INTO v_id_subv
              FROM subvencion_combustible
             WHERE id_combustible = v_veh_comb
               AND segmento = 'GENERAL'
               AND TRUNC(:NEW.fecha_hora) >= fecha_inicio
               AND (fecha_fin IS NULL OR TRUNC(:NEW.fecha_hora) <= fecha_fin)
             FETCH FIRST 1 ROWS ONLY;
            :NEW.id_subvencion := v_id_subv;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20015, 'RN-01: No existe una subvención vigente para este combustible en la fecha indicada.');
        END;
    END IF;
END;
@@

-- 3. INTEGRIDAD DE CARGA: NO ELIMINAR Y NO REVERTIR ANULACIONES (RN-08, RS-08)
CREATE OR REPLACE TRIGGER trg_carga_inmutabilidad
BEFORE UPDATE OR DELETE ON carga
FOR EACH ROW
BEGIN
    IF DELETING THEN
        RAISE_APPLICATION_ERROR(-20020, 'RN-08: Las cargas no pueden eliminarse. Debe anularlas cambiando su estado.');
    END IF;
    IF UPDATING THEN
        IF :OLD.estado = 'ANULADA' AND :NEW.estado = 'VALIDA' THEN
            RAISE_APPLICATION_ERROR(-20021, 'RS-08: Una carga ANULADA no puede volver a estado VALIDA.');
        END IF;
        IF :NEW.estado = 'ANULADA' AND (:NEW.motivo_anulacion IS NULL OR TRIM(:NEW.motivo_anulacion) = '') THEN
            RAISE_APPLICATION_ERROR(-20022, 'RN-08: Debe especificar un motivo para anular la carga.');
        END IF;
    END IF;
END;
@@

-- 4. INMUTABILIDAD DE AUDITORÍA / HISTORIAL (RA-06, Escenario E-12)
CREATE OR REPLACE TRIGGER trg_historial_inmutable
BEFORE UPDATE OR DELETE ON historial
FOR EACH ROW
BEGIN
    RAISE_APPLICATION_ERROR(-20030, 'RA-06: Violación de seguridad. Los registros de auditoría en HISTORIAL son inmutables.');
END;
@@

-- 5. TRIGGERS DE AUDITORÍA EN TABLAS CRÍTICAS (RN-16, RA-02, RA-07)
CREATE OR REPLACE TRIGGER trg_aud_carga
AFTER INSERT OR UPDATE ON carga
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('CARGA', :NEW.id_carga, 'INSERT', 'REGISTRO', NULL,
                'Veh:' || :NEW.id_vehiculo || '|Litros:' || :NEW.cantidad_litros || '|Est:' || :NEW.estado,
                :NEW.id_funcionario);
    ELSIF UPDATING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('CARGA', :NEW.id_carga, 'UPDATE', 'ESTADO',
                :OLD.estado || ' (' || :OLD.cantidad_litros || 'L)',
                :NEW.estado || ' - ' || NVL(:NEW.motivo_anulacion, 'Sin motivo'),
                :NEW.id_funcionario);
    END IF;
END;
@@

CREATE OR REPLACE TRIGGER trg_aud_alerta
AFTER UPDATE ON alerta
FOR EACH ROW
BEGIN
    INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
    VALUES ('ALERTA', :NEW.id_alerta, 'UPDATE', 'ESTADO',
            :OLD.estado,
            :NEW.estado || ' | Obs: ' || NVL(:NEW.observacion, ''),
            :NEW.id_funcionario_revisor);
END;
@@

CREATE OR REPLACE TRIGGER trg_aud_vehiculo
AFTER UPDATE ON vehiculo
FOR EACH ROW
BEGIN
    IF :OLD.estado <> :NEW.estado THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('VEHICULO', :NEW.id_vehiculo, 'UPDATE', 'ESTADO',
                :OLD.estado,
                :NEW.estado || ' | Motivo: ' || NVL(:NEW.motivo_bloqueo, 'N/A'));
    END IF;
END;
@@

CREATE OR REPLACE TRIGGER trg_aud_regla_deteccion
AFTER INSERT OR UPDATE ON regla_deteccion
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('REGLA_DETECCION', :NEW.id_regla, 'INSERT', 'UMBRAL', NULL,
                :NEW.codigo || ' Umbral=' || :NEW.valor_umbral || ' Ventana=' || :NEW.ventana_horas || 'h');
    ELSIF UPDATING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('REGLA_DETECCION', :NEW.id_regla, 'UPDATE', 'CONFIGURACION',
                'Umbral=' || :OLD.valor_umbral || '|Ventana=' || :OLD.ventana_horas || '|Activa=' || :OLD.activa,
                'Umbral=' || :NEW.valor_umbral || '|Ventana=' || :NEW.ventana_horas || '|Activa=' || :NEW.activa);
    END IF;
END;
@@

-- 6. MOTOR DE DETECCIÓN DE CARGAS IRREGULARES (RD-01 a RD-06, RF-14 a RF-16)
CREATE OR REPLACE TRIGGER trg_motor_deteccion_cargas
FOR INSERT ON carga
COMPOUND TRIGGER

    TYPE t_carga_rec IS RECORD (
        id_carga        carga.id_carga%TYPE,
        id_vehiculo     carga.id_vehiculo%TYPE,
        id_persona      carga.id_persona%TYPE,
        id_surtidor     carga.id_surtidor%TYPE,
        fecha_hora      carga.fecha_hora%TYPE,
        cantidad_litros carga.cantidad_litros%TYPE,
        estado          carga.estado%TYPE
    );
    TYPE t_carga_tab IS TABLE OF t_carga_rec INDEX BY PLS_INTEGER;
    g_cargas t_carga_tab;

    AFTER EACH ROW IS
        v_idx PLS_INTEGER := g_cargas.COUNT + 1;
    BEGIN
        IF :NEW.estado = 'VALIDA' THEN
            g_cargas(v_idx).id_carga        := :NEW.id_carga;
            g_cargas(v_idx).id_vehiculo     := :NEW.id_vehiculo;
            g_cargas(v_idx).id_persona      := :NEW.id_persona;
            g_cargas(v_idx).id_surtidor     := :NEW.id_surtidor;
            g_cargas(v_idx).fecha_hora      := :NEW.fecha_hora;
            g_cargas(v_idx).cantidad_litros := :NEW.cantidad_litros;
            g_cargas(v_idx).estado          := :NEW.estado;
        END IF;
    END AFTER EACH ROW;

    AFTER STATEMENT IS
        v_id_tipo_veh    vehiculo.id_tipo_vehiculo%TYPE;
        v_cap_tanque     vehiculo.capacidad_tanque%TYPE;
        v_vol_max_tv     tipo_vehiculo.volumen_max_diario%TYPE;
        v_id_propietario propiedad_vehiculo.id_persona%TYPE;
        v_lat_actual     estacion.latitud%TYPE;
        v_lon_actual     estacion.longitud%TYPE;
        v_id_est_actual  estacion.id_estacion%TYPE;

        v_val_observado  NUMBER;
        v_umbral_efect   NUMBER;
        v_lat_prev       estacion.latitud%TYPE;
        v_lon_prev       estacion.longitud%TYPE;
        v_fh_prev        carga.fecha_hora%TYPE;
        v_dist_km        NUMBER;
        v_horas_dif      NUMBER;
    BEGIN
        FOR i IN 1 .. g_cargas.COUNT LOOP
            SELECT v.id_tipo_vehiculo, v.capacidad_tanque, tv.volumen_max_diario
              INTO v_id_tipo_veh, v_cap_tanque, v_vol_max_tv
              FROM vehiculo v
              JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
             WHERE v.id_vehiculo = g_cargas(i).id_vehiculo;

            SELECT e.id_estacion, e.latitud, e.longitud
              INTO v_id_est_actual, v_lat_actual, v_lon_actual
              FROM surtidor s
              JOIN estacion e ON e.id_estacion = s.id_estacion
             WHERE s.id_surtidor = g_cargas(i).id_surtidor;

            BEGIN
                SELECT id_persona INTO v_id_propietario
                  FROM propiedad_vehiculo
                 WHERE id_vehiculo = g_cargas(i).id_vehiculo
                   AND fecha_fin IS NULL
                 FETCH FIRST 1 ROWS ONLY;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    v_id_propietario := g_cargas(i).id_persona;
            END;

            FOR r IN (
                SELECT * FROM regla_deteccion
                 WHERE activa = 'S'
                   AND TRUNC(g_cargas(i).fecha_hora) >= fecha_inicio
                   AND (fecha_fin IS NULL OR TRUNC(g_cargas(i).fecha_hora) <= fecha_fin)
                   AND (id_tipo_vehiculo IS NULL OR id_tipo_vehiculo = v_id_tipo_veh)
            ) LOOP
                v_val_observado := 0;
                v_umbral_efect  := r.valor_umbral;

                IF r.codigo = 'RD-01' THEN
                    IF r.ambito = 'PROPIETARIO' THEN
                        SELECT NVL(SUM(c.cantidad_litros), 0) INTO v_val_observado
                          FROM carga c
                          JOIN propiedad_vehiculo pv ON pv.id_vehiculo = c.id_vehiculo AND pv.fecha_fin IS NULL
                         WHERE pv.id_persona = v_id_propietario
                           AND c.estado = 'VALIDA'
                           AND c.fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                                AND g_cargas(i).fecha_hora;
                        v_umbral_efect := r.valor_umbral * (1 + r.margen_error_pct / 100);
                    ELSE
                        SELECT NVL(SUM(cantidad_litros), 0) INTO v_val_observado
                          FROM carga
                         WHERE id_vehiculo = g_cargas(i).id_vehiculo
                           AND estado = 'VALIDA'
                           AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                                AND g_cargas(i).fecha_hora;
                        v_umbral_efect := LEAST(r.valor_umbral, v_vol_max_tv) * (1 + r.margen_error_pct / 100);
                    END IF;

                ELSIF r.codigo = 'RD-02' THEN
                    SELECT COUNT(DISTINCT s.id_estacion) INTO v_val_observado
                      FROM carga c
                      JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                     WHERE c.id_vehiculo = g_cargas(i).id_vehiculo
                       AND c.estado = 'VALIDA'
                       AND c.fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF r.codigo = 'RD-03' THEN
                    SELECT COUNT(*) INTO v_val_observado
                      FROM carga
                     WHERE id_vehiculo = g_cargas(i).id_vehiculo
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF r.codigo = 'RD-04' THEN
                    SELECT ROUND((NVL(SUM(cantidad_litros), 0) / v_cap_tanque) * 100, 2) INTO v_val_observado
                      FROM carga
                     WHERE id_vehiculo = g_cargas(i).id_vehiculo
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF r.codigo = 'RD-05' THEN
                    BEGIN
                        SELECT e.latitud, e.longitud, c.fecha_hora
                          INTO v_lat_prev, v_lon_prev, v_fh_prev
                          FROM carga c
                          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                          JOIN estacion e ON e.id_estacion = s.id_estacion
                         WHERE c.id_vehiculo = g_cargas(i).id_vehiculo
                           AND c.estado = 'VALIDA'
                           AND c.id_carga <> g_cargas(i).id_carga
                           AND c.fecha_hora <= g_cargas(i).fecha_hora
                         ORDER BY c.fecha_hora DESC
                         FETCH FIRST 1 ROWS ONLY;

                        v_dist_km := fn_distancia_haversine(v_lat_prev, v_lon_prev, v_lat_actual, v_lon_actual);
                        v_horas_dif := (CAST(g_cargas(i).fecha_hora AS DATE) - CAST(v_fh_prev AS DATE)) * 24;
                        IF v_horas_dif > 0 AND v_dist_km > 5 THEN
                            v_val_observado := ROUND(v_dist_km / v_horas_dif, 2);
                        ELSIF v_horas_dif = 0 AND v_dist_km > 5 THEN
                            v_val_observado := 9999;
                        END IF;
                    EXCEPTION
                        WHEN NO_DATA_FOUND THEN
                            v_val_observado := 0;
                    END;

                ELSIF r.codigo = 'RD-06' THEN
                    v_val_observado := ROUND((g_cargas(i).cantidad_litros / v_cap_tanque) * 100, 2);
                    v_umbral_efect  := r.valor_umbral * (1 + r.margen_error_pct / 100);
                END IF;

                IF v_val_observado > v_umbral_efect THEN
                    INSERT INTO alerta (id_carga, id_regla, fecha_hora, valor_detectado, valor_umbral, detalle)
                    SELECT g_cargas(i).id_carga, r.id_regla, g_cargas(i).fecha_hora,
                           v_val_observado, ROUND(v_umbral_efect, 2),
                           'Regla ' || r.codigo || ' (' || r.nombre || '): detectado ' ||
                           v_val_observado || ' vs umbral ' || ROUND(v_umbral_efect, 2)
                      FROM DUAL
                     WHERE NOT EXISTS (
                         SELECT 1 FROM alerta a
                          WHERE a.id_carga = g_cargas(i).id_carga AND a.id_regla = r.id_regla
                     );
                END IF;
            END LOOP;
        END LOOP;
    END AFTER STATEMENT;
END trg_motor_deteccion_cargas;
@@