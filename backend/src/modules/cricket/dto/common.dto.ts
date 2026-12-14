import { ApiPropertyOptional } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsBoolean, IsOptional, IsUUID } from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';

/** `?flag=true` / `?flag=1` in a query string. */
export const queryBoolean = ({ value }: { value: unknown }): unknown =>
  value === 'true' || value === '1'
    ? true
    : value === 'false' || value === '0'
      ? false
      : value;

/** `null` and `undefined` mean different things in a write (clear vs keep). */
export const notNull = (_: object, v: unknown): boolean => v !== undefined;

/** Admin-panel lists across every club, optionally one club. */
export class AdminListQuery extends PageQuery {
  @ApiPropertyOptional({ description: 'Only this club' })
  @IsOptional()
  @IsUUID('loose')
  clubId?: string;
}

/** What to send with a match: its ball log and availability answers. */
export class MatchIncludeQuery {
  @ApiPropertyOptional({
    description: 'Send the ball-by-ball log (inningsNo, seq, payload)',
  })
  @IsOptional()
  @Transform(queryBoolean)
  @IsBoolean()
  withBalls?: boolean;

  @ApiPropertyOptional({
    description: "Send the members' availability answers (members only)",
  })
  @IsOptional()
  @Transform(queryBoolean)
  @IsBoolean()
  withAvailability?: boolean;
}
