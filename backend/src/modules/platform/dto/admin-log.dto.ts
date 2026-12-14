import { ApiProperty, ApiPropertyOptional } from '@nestjs/swagger';
import { IsOptional, IsString, Length, MaxLength } from 'class-validator';

/** legacy admin_log(p_action, p_target_type, p_target_id, p_target_name, p_summary) */
export class LogActionDto {
  @ApiProperty({ example: 'club.update', minLength: 3, maxLength: 60 })
  @IsString()
  @Length(3, 60)
  action: string;

  @ApiPropertyOptional({ example: 'club', nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(60)
  targetType?: string | null;

  @ApiPropertyOptional({ nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  targetId?: string | null;

  @ApiPropertyOptional({ example: 'Lahore Lions', nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(500)
  targetName?: string | null;

  @ApiPropertyOptional({
    description: 'What changed; kept to its first 500 characters',
    nullable: true,
  })
  @IsOptional()
  @IsString()
  @MaxLength(20_000)
  summary?: string | null;
}
