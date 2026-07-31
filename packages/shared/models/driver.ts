export type DriverApprovalStatus = 'pending' | 'approved' | 'rejected';

export interface Driver {
  id: string;
  user_id: string;
  document_number: string | null;
  birth_date: string | null;
  approval_status: DriverApprovalStatus;
  is_online: boolean;
  current_lat: number | null;
  current_lng: number | null;
  rating: number;
  total_trips: number;
  created_at: string;
  updated_at: string;
}
