import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import prisma from '../models/prisma.js';
import {fail} from '../middleware/security.js';
const safe=u=>({id:u.usuario_id,nombres:u.nombres,apellidos:u.apellidos,email:u.email,rol:u.rol.nombre});
export async function register(req,res){const {nombres,apellidos,email,password}=req.body;const rol=await prisma.rol.findUnique({where:{nombre:'CLIENTE'}});const u=await prisma.usuario.create({data:{nombres,apellidos,email,password_hash:await bcrypt.hash(password,12),rol_id:rol.rol_id},include:{rol:true}});res.status(201).json(safe(u));}
export async function login(req,res){const {email,password}=req.body;const u=await prisma.usuario.findUnique({where:{email},include:{rol:true}});if(!u?.activo||!await bcrypt.compare(password,u.password_hash))throw fail(401,'Credenciales invalidas');const s=await prisma.sesion_usuario.create({data:{usuario_id:u.usuario_id,resultado:'EXITO'}});const token=jwt.sign({sid:s.sesion_id},process.env.JWT_SECRET,{subject:String(u.usuario_id),expiresIn:'2h',algorithm:'HS256'});res.json({token,usuario:safe(u)});}
export function me(req,res){res.json(safe(req.user));}
export async function logout(req,res){await prisma.sesion_usuario.update({where:{sesion_id:req.session.sesion_id},data:{fin:new Date()}});res.status(204).end();}