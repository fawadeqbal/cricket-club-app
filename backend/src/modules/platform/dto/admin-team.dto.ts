import { ApiProperty } from '@nestjs/swagger';
import { IsString, MaxLength } from 'class-validator';
import { PLATFORM_ROLES } from '../../access/permissions.js';

/** legacy admin_add_admin(p_email, p_role): adds an admin, or changes their role. */
export class AddAdminDto {
  @ApiProperty({
    example: 'staff@example.com',
    description: 'The account must have signed in once',
  })
  @IsString()
  @MaxLength(320)
  email: string;

  @ApiProperty({ enum: PLATFORM_ROLES })
  @IsString()
  @MaxLength(40)
  role: string;
}
