# GroupFlow

เว็บแอปภาษาไทยสำหรับแบ่งงาน ติดตามกำหนดส่ง และบันทึกเวลาทำงานของสมาชิกในกลุ่ม ใช้ Supabase Anonymous Auth, Postgres, Row Level Security และ Realtime

## ตั้งค่า Supabase

1. สร้าง Supabase project แล้วเปิด SQL Editor
2. รันไฟล์ `supabase/schema.sql` หนึ่งครั้ง เพื่อสร้างตาราง, RLS, profile trigger และ RPC สำหรับสร้าง/เข้าร่วม workspace ด้วยโค้ด
3. ใน Authentication settings เปิด Anonymous Sign-Ins
4. คัดลอก `.env.example` เป็น `.env.local` แล้วกรอก Project URL และ publishable/anon key ห้ามใส่ `service_role` key ในแอปหรือ GitHub Pages

```sh
npm install
npm run dev
```

เมื่อเปิดแอปครั้งแรก ให้ใส่ชื่อแล้วเลือกสร้างโปรเจกต์กลุ่ม ระบบจะแสดงโค้ดเชิญสำหรับแชร์ให้เพื่อน สมาชิกใหม่ใส่ชื่อและโค้ดเดียวกันเพื่อเข้าร่วม งานและเวลาจะซิงก์ผ่าน Supabase Realtime ชื่อเป็นเพียงชื่อแสดงผล ไม่ใช่ข้อมูลยืนยันตัวตน; session ใช้ Supabase Anonymous Auth เพื่อบังคับใช้ RLS

## Deploy ด้วย GitHub Pages

1. สร้าง GitHub repository แล้ว push branch `main`
2. เพิ่ม repository Actions secrets ชื่อ `VITE_SUPABASE_URL` และ `VITE_SUPABASE_ANON_KEY` จาก Supabase project settings
3. ใน repository settings เปิด Pages โดยเลือก source เป็น GitHub Actions
4. push เข้า `main` หรือสั่ง workflow `Deploy GroupFlow to GitHub Pages` จากแท็บ Actions

Workflow จะ build ด้วย Vite และ deploy โฟลเดอร์ `dist` โดยตั้ง base path ตามชื่อ repository ให้อัตโนมัติ

## ตรวจสอบก่อนใช้งานจริง

```sh
npm run build
npm run preview
```

ก่อนเปิดใช้งานจริง ให้ตรวจว่า Anonymous Sign-Ins เปิดอยู่และตั้งค่า RLS จาก `supabase/schema.sql` แล้ว อย่าใส่ `service_role` key ในแอป