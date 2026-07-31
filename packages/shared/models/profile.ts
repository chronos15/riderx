export type UserRole = 'client' | 'driver' | 'admin';
export type UserStatus = 'active' | 'blocked' | 'pending';

export interface Profile {
  id: string;
  name: string | null;
  phone: string | null;
  avatar_url: string | null;
  role: UserRole;
  status: UserStatus;
  created_at: string;
  updated_at: string;
}
