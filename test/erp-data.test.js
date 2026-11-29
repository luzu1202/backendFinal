import {test} from 'node:test';
import assert from 'node:assert/strict';
import {models,readTable} from '../controllers/admin.js';
import prisma from '../models/prisma.js';
for(const name of models)test('ERP database query '+name,async()=>{let rows;await readTable(name,{json:value=>{rows=value;}});assert.ok(Array.isArray(rows));assert.ok(rows.length<=100);for(const row of rows)for(const key of Object.keys(row))assert.doesNotMatch(key,/password|hash|token|secreto|secret|clave|identificacion|telefono|email|direccion|salario|user_agent/i);});
test.after(async()=>{await prisma.$disconnect();});