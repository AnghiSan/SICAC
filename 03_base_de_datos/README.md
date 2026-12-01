# Implementación de Base de Datos — SICAC (Oracle 23ai)

Scripts SQL organizados en orden secuencial de despliegue:

1. `01_seguridad_esquema.sql` — Creación de usuarios, roles RBAC (`SICAC_OWNER`, `SICAC_APP_USER`, `SICAC_AUDITOR_USER`) y privilegios de mínimo privilegio.
2. `02_creacion_tablas.sql` — Creación del modelo físico relacional, restricciones de integridad y claves foráneas.
3. `03_plsql_triggers_motor.sql` — Función geoespacial (`FN_DISTANCIA_HAVERSINE`), motor automático de detección de fraude y triggers de auditoría e inmutabilidad.
4. `04_vistas_permisos.sql` — Vistas analíticas de subvención, vista de enmascaramiento de datos sensibles (`VW_PERSONA_ENMASCARADA`) y asignación de permisos.
