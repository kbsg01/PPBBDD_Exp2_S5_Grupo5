/* ============================================================
   EXP2 - S5 - Sumativa 2 - Programación de Bases de Datos
   Grupo 5:
   - Karla Santibáñez Gutiérrez
============================================================ */
alter session set nls_date_format = 'DD/MM/YYYY';
   SET SERVEROUTPUT ON;

/* ------------------------------------------------------------
   1) VARIABLE BIND: período de ejecución (paramétrico, sin fechas fijas)
   - Se aplica formato DD/MM/YYYY a la variable para evitar problemas de compatibilidad en la ejecución del proceso.
------------------------------------------------------------ */
VARIABLE b_fecha_proceso VARCHAR2(10);
--EXEC :b_fecha_proceso := TO_CHAR(SYSDATE, 'DD/MM/YYYY');
EXEC :b_fecha_proceso := TO_CHAR(SYSDATE, 'DD/MM/YYYY');

declare
/* VARRAY tipos */
   type t_varray_cod is
      varray(2) of number(4);
   v_codigos t_varray_cod := t_varray_cod(102, 103);

/* Control */
   v_fecha_proceso   date := TO_DATE(:b_fecha_proceso, 'DD/MM/YYYY');
   v_anio_objetivo   number(4);
   v_total_registros pls_integer := 0;
   v_contador_ok     pls_integer := 0;

  /* Cálculo aporte */
   v_porc_aporte     number(2);
   v_aporte          number(10);

  /* Resumen */
   v_mes_anno        varchar2(6);
   v_suma_monto      number(10);
   v_suma_aporte     number(10);
   v_existen_filas   boolean;
   v_nombre_tipo     varchar2(50);

/* ============================================================
   Cursores explícitos
   ============================================================ */
/* ============================================================
   Cursor 1: DETALLE (sin parámetros)
   - Orden requerido: fecha_transaccion ASC, numrun ASC
   ============================================================ */
   cursor c_detalle is
   select c.numrun,
         c.dvrun,
         tc.nro_tarjeta,
         tt.nro_transaccion,
         tt.fecha_transaccion,
         tt.cod_tptran_tarjeta as cod_tipo,
         tt.monto_total_transaccion as monto_total
   from transaccion_tarjeta_cliente tt
   join tarjeta_cliente tc
   on tc.nro_tarjeta = tt.nro_tarjeta
   join cliente c
   on c.numrun = tc.numrun
   where extract(year from tt.fecha_transaccion) = v_anio_objetivo
      and tt.cod_tptran_tarjeta in ( v_codigos(1),
                                    v_codigos(2) )
   order by tt.fecha_transaccion asc,
            c.numrun asc;

/* ============================================================
   Cursor 2: RESUMEN (con parámetros)
   - Entrega montos por transacción del mes/código
   - El aporte se calcula en PL/SQL (NO en SELECT)
     ============================================================ */
   cursor c_trans_mes (
      p_mes_anno varchar2,
      p_cod      number
   ) is
   select tt.monto_total_transaccion as monto_total
   from transaccion_tarjeta_cliente tt
   where extract(year from tt.fecha_transaccion) = v_anio_objetivo
      and to_char(
      tt.fecha_transaccion,
      'MMYYYY'
   ) = p_mes_anno
      and tt.cod_tptran_tarjeta = p_cod;


/* ============================================================
   Excepciones
============================================================ */
   e_tramo_no_definido exception;   -- definida por usuario
   e_tabla_no_existe exception;   -- no predefinida
   pragma exception_init ( e_tabla_no_existe,-942 );

begin
   /* Año objetivo: año anterior a la fecha de proceso */
   v_anio_objetivo := extract(year from v_fecha_proceso) - 1;
   dbms_output.put_line('Fecha proceso (bind): ' || to_char(
      v_fecha_proceso,
      'DD/MM/YYYY'
   ));
   dbms_output.put_line('Año objetivo a informar: ' || v_anio_objetivo);

  /* Truncado en tiempo de ejecución */
   execute immediate 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
   execute immediate 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

  /* Total registros a procesar para control de commit */
   select count(*)
   into v_total_registros
   from transaccion_tarjeta_cliente tt
   where extract(year from tt.fecha_transaccion) = v_anio_objetivo
      and tt.cod_tptran_tarjeta in ( v_codigos(1),
                                    v_codigos(2) );

   dbms_output.put_line('Total transacciones a procesar: ' || v_total_registros);

/* ============================================================
   4) Procesamiento DETALLE_APORTE_SBIF (cursor sin parámetros)
      - Cálculo del aporte SBIF en PL/SQL
      - Orden: fecha_transaccion asc, numrun asc
============================================================ */
   for rec in c_detalle loop
    /* Obtener porcentaje por tramo (monto_total) */
      begin
         select porc_aporte_sbif
         into v_porc_aporte
         from tramo_aporte_sbif
         where rec.monto_total between tramo_inf_av_sav and tramo_sup_av_sav;
      exception
         when no_data_found then
            raise e_tramo_no_definido;
      end;

    /* Cálculo aporte redondeado a entero */
      v_aporte := round(rec.monto_total * v_porc_aporte / 100);

    /* Obtener nombre del tipo desde catálogo (evita problemas de tildes en filtros) */
      select nombre_tptran_tarjeta
      into v_nombre_tipo
      from tipo_transaccion_tarjeta
      where cod_tptran_tarjeta = rec.cod_tipo;

    /* Insert detalle */
      insert into detalle_aporte_sbif (
         numrun,
         dvrun,
         nro_tarjeta,
         nro_transaccion,
         fecha_transaccion,
         tipo_transaccion,
         monto_transaccion,
         aporte_sbif
      ) values ( rec.numrun,
               rec.dvrun,
               rec.nro_tarjeta,
               rec.nro_transaccion,
               rec.fecha_transaccion,
               v_nombre_tipo,
               rec.monto_total,
               v_aporte );

      v_contador_ok := v_contador_ok + 1;
   end loop;

   dbms_output.put_line('Procesadas OK (detalle): ' || v_contador_ok);

/* ============================================================
   5) Procesamiento RESUMEN_APORTE_SBIF
   - Orden asc por mes/año y tipo (requisito)
   - El aporte total se suma en PL/SQL usando cursor con parámetros
============================================================ */

   for m in (
      select to_char(
         tt.fecha_transaccion,
         'MMYYYY'
      ) as mes_anno
      from transaccion_tarjeta_cliente tt
      where extract(year from tt.fecha_transaccion) = v_anio_objetivo
         and tt.cod_tptran_tarjeta in ( v_codigos(1),
                                       v_codigos(2) )
      group by to_char(
         tt.fecha_transaccion,
         'MMYYYY'
      )
      order by min(tt.fecha_transaccion) asc
   ) loop
      v_mes_anno := m.mes_anno;

    /* recorremos tipos en orden del VARRAY (102-103) */
      for i in 1..v_codigos.count loop
         v_suma_monto := 0;
         v_suma_aporte := 0;
         v_existen_filas := false;
         for t in c_trans_mes(
            v_mes_anno,
            v_codigos(i)
         ) loop
            v_existen_filas := true;

        /* Por cada transacción: tramo -> % -> aporte */
            begin
               select porc_aporte_sbif
               into v_porc_aporte
               from tramo_aporte_sbif
               where t.monto_total between tramo_inf_av_sav and tramo_sup_av_sav;
            exception
               when no_data_found then
                  raise e_tramo_no_definido;
            end;

            v_aporte := round(t.monto_total * v_porc_aporte / 100);
            v_suma_monto := v_suma_monto + t.monto_total;
            v_suma_aporte := v_suma_aporte + v_aporte;
         end loop;

         if v_existen_filas then
        /* Nombre de tipo por código */
            select nombre_tptran_tarjeta
            into v_nombre_tipo
            from tipo_transaccion_tarjeta
            where cod_tptran_tarjeta = v_codigos(i);

            insert into resumen_aporte_sbif (
               mes_anno,
               tipo_transaccion,
               monto_total_transacciones,
               aporte_total_abif
            ) values ( v_mes_anno,
                     v_nombre_tipo,
                     v_suma_monto,
                     v_suma_aporte );
         end if;

      end loop;
   end loop;

/* ============================================================
   6) Confirmación de transacciones (COMMIT) solo si terminó OK
   - Se compara contador OK vs total registros
============================================================ */
   if v_contador_ok = v_total_registros then
      commit;
      dbms_output.put_line('COMMIT OK: proceso finalizó correctamente.');
   else
      rollback;
      dbms_output.put_line('ROLLBACK: no se procesaron todos los registros.');
   end if;

exception
  /* Predefinida */
   when dup_val_on_index then
      rollback;
      dbms_output.put_line('ERR_DUP_VAL_ON_INDEX: clave duplicada.');

  /* Definida por usuario */
   when e_tramo_no_definido then
      rollback;
      dbms_output.put_line('ERR_TRAMO_NO_DEFINIDO: no existe tramo para algún monto.');

  /* No predefinida */
   when e_tabla_no_existe then
      rollback;
      dbms_output.put_line('ERR_ORA_00942: tabla o vista no existe.');
   when others then
      rollback;
      dbms_output.put_line('ERR_OTROS: '
                           || sqlcode
                           || ' - ' || sqlerrm);
end;
/

/*=======================================================
   Consultas de validación
=======================================================*/
-- consulta detalles con con lógica de cálculo (sin usar detalle_aporte_sbif)
-- select c.numrun,
--       c.dvrun,
--       tc.nro_tarjeta,
--       tt.nro_transaccion,
--       tt.fecha_transaccion,
--       tt.cod_tptran_tarjeta as cod_tipo,
--       tt.monto_total_transaccion as monto_total,
--       round(tt.monto_total_transaccion * (select porc_aporte_sbif
--                from tramo_aporte_sbif
--                where tt.monto_total_transaccion between tramo_inf_av_sav and tramo_sup_av_sav) / 100) as aporte_calculado
-- from transaccion_tarjeta_cliente tt
-- join tarjeta_cliente tc
-- on tc.nro_tarjeta = tt.nro_tarjeta
-- join cliente c
-- on c.numrun = tc.numrun
-- where extract(year from tt.fecha_transaccion) = 2025
--    and tt.cod_tptran_tarjeta in ( 102, 103 )
-- order by tt.fecha_transaccion asc,
--          c.numrun asc;  

-- Consulta detalle insertado
select *
   from detalle_aporte_sbif;

-- consulta resumen con lógica de cálculo (sin usar resumen_aporte_sbif)
-- select to_char(
--          tt.fecha_transaccion,
--          'MMYYYY'
--       ) as mes_anno,
--       tt.cod_tptran_tarjeta,
--       sum(tt.monto_total_transaccion) as suma_monto,
--       sum(round(tt.monto_total_transaccion *
--                (select porc_aporte_sbif
--                from tramo_aporte_sbif
--                where tt.monto_total_transaccion between tramo_inf_av_sav and tramo_sup_av_sav) / 100)) as suma_aporte
-- from transaccion_tarjeta_cliente tt
-- where extract(year from tt.fecha_transaccion) = 2025
--    and tt.cod_tptran_tarjeta in ( 102, 103 )
-- group by to_char(
--          tt.fecha_transaccion,
--          'MMYYYY'      ),
--       tt.cod_tptran_tarjeta
-- order by min(tt.fecha_transaccion) asc,
--          tt.cod_tptran_tarjeta asc;

-- Consulta resumen insertado
select *
   from resumen_aporte_sbif;
