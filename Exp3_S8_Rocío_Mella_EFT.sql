--------------------------------------------------------
-- 1. FUNCIÓN: Obtener la Agencia del Huésped
--------------------------------------------------------
CREATE OR REPLACE FUNCTION FN_AGENCIA(p_id_huesped NUMBER) RETURN VARCHAR2 IS
    v_agencia VARCHAR2(40);
    v_error_msg VARCHAR2(250);
BEGIN
    SELECT a.nom_agencia INTO v_agencia
    FROM huesped h
    JOIN agencia a ON h.id_agencia = a.id_agencia
    WHERE h.id_huesped = p_id_huesped;
    
    RETURN v_agencia;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, 'FN_AGENCIA', 'ORA-01403: Huesped ' || p_id_huesped || ' sin datos');
        RETURN 'NO REGISTRA AGENCIA';
    WHEN OTHERS THEN
        v_error_msg := SUBSTR(SQLERRM, 1, 250);
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, 'FN_AGENCIA', v_error_msg);
        RETURN 'NO REGISTRA AGENCIA';
END;
/

--------------------------------------------------------
-- 2. FUNCIÓN: Obtener el Monto de Consumos
--------------------------------------------------------
CREATE OR REPLACE FUNCTION FN_MONTO_CONSUMOS(p_id_huesped NUMBER) RETURN NUMBER IS
    v_total_consumos NUMBER;
BEGIN
    SELECT NVL(monto_consumos, 0) INTO v_total_consumos
    FROM total_consumos
    WHERE id_huesped = p_id_huesped;
    
    RETURN v_total_consumos;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 0;
    WHEN OTHERS THEN
        RETURN 0;
END;
/

--------------------------------------------------------
-- 3. PACKAGE: Especificación y Cuerpo (PKG_COBRANZA)
--------------------------------------------------------
CREATE OR REPLACE PACKAGE PKG_COBRANZA IS
    v_monto_tours NUMBER;
    FUNCTION FN_MONTO_TOURS(p_id_huesped NUMBER) RETURN NUMBER;
END PKG_COBRANZA;
/

CREATE OR REPLACE PACKAGE BODY PKG_COBRANZA IS
    FUNCTION FN_MONTO_TOURS(p_id_huesped NUMBER) RETURN NUMBER IS
        v_total NUMBER := 0;
    BEGIN
        SELECT NVL(SUM(t.valor_tour * ht.num_personas), 0)
        INTO v_total
        FROM huesped_tour ht
        JOIN tour t ON ht.id_tour = t.id_tour
        WHERE ht.id_huesped = p_id_huesped;

        RETURN v_total;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RETURN 0;
        WHEN OTHERS THEN
            RETURN 0;
    END FN_MONTO_TOURS;
END PKG_COBRANZA;
/

--------------------------------------------------------
-- 4. PROCEDIMIENTO PRINCIPAL: Procesar Pagos
--------------------------------------------------------
CREATE OR REPLACE PROCEDURE SP_PROCESAR_PAGOS (
    p_fecha_proceso DATE,
    p_valor_dolar NUMBER
) IS
    v_agencia               VARCHAR2(40);
    v_consumos_usd          NUMBER;
    v_tours_usd             NUMBER;
    v_alojamiento_usd       NUMBER;
    v_valor_personas_usd    NUMBER;
    v_subtotal_usd          NUMBER;
    v_descuento_consumo_usd NUMBER;
    v_descuento_agencia_usd NUMBER;
    v_total_usd             NUMBER;
BEGIN
    -- Limpieza de tablas
    EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_diario_huespedes';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE reg_errores';
    
    FOR r IN (
        SELECT h.id_huesped, 
               h.nom_huesped || ' ' || h.appat_huesped || ' ' || h.apmat_huesped AS nombre_completo,
               res.id_reserva,
               res.estadia
        FROM reserva res
        JOIN huesped h ON res.id_huesped = h.id_huesped
        WHERE (res.ingreso + res.estadia) = p_fecha_proceso
    ) LOOP
        v_agencia      := FN_AGENCIA(r.id_huesped);
        v_consumos_usd := FN_MONTO_CONSUMOS(r.id_huesped);
        
        PKG_COBRANZA.v_monto_tours := PKG_COBRANZA.FN_MONTO_TOURS(r.id_huesped);
        v_tours_usd := PKG_COBRANZA.v_monto_tours;
        
        BEGIN
            SELECT pct INTO v_descuento_consumo_usd
            FROM tramos_consumos
            WHERE v_consumos_usd BETWEEN vmin_tramo AND vmax_tramo;
            
            v_descuento_consumo_usd := v_consumos_usd * v_descuento_consumo_usd;
        EXCEPTION
            WHEN OTHERS THEN
                v_descuento_consumo_usd := 0;
        END;

        SELECT NVL(SUM((hab.valor_habitacion + hab.valor_minibar) * r.estadia), 0)
        INTO v_alojamiento_usd
        FROM detalle_reserva dr
        JOIN habitacion hab ON dr.id_habitacion = hab.id_habitacion
        WHERE dr.id_reserva = r.id_reserva;
        
        -- Cobro por personas a USD
        v_valor_personas_usd := (35000 / p_valor_dolar) * 1; 
        
        v_subtotal_usd := v_alojamiento_usd + v_consumos_usd + v_tours_usd + v_valor_personas_usd;
        
        IF UPPER(v_agencia) = 'VIAJES ALBERTI' THEN
            v_descuento_agencia_usd := v_subtotal_usd * 0.12;
        ELSE
            v_descuento_agencia_usd := 0;
        END IF;
        
        -- Total final
        v_total_usd := v_subtotal_usd - v_descuento_consumo_usd - v_descuento_agencia_usd;
        
        INSERT INTO detalle_diario_huespedes (
            id_huesped, nombre, agencia, alojamiento, consumos, tours, 
            subtotal_pago, descuento_consumos, descuentos_agencia, total
        ) VALUES (
            r.id_huesped,
            r.nombre_completo,
            v_agencia,
            ROUND(v_alojamiento_usd * p_valor_dolar),
            ROUND(v_consumos_usd * p_valor_dolar),
            ROUND(v_tours_usd * p_valor_dolar),
            ROUND(v_subtotal_usd * p_valor_dolar),
            ROUND(v_descuento_consumo_usd * p_valor_dolar),
            ROUND(v_descuento_agencia_usd * p_valor_dolar),
            ROUND(v_total_usd * p_valor_dolar)
        );
    END LOOP;
    
    COMMIT;
END SP_PROCESAR_PAGOS;
/

BEGIN
    SP_PROCESAR_PAGOS(TO_DATE('18/08/2021', 'DD/MM/YYYY'), 915);
END;
/

SELECT * FROM detalle_diario_huespedes;