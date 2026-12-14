import {
  ApiProperty,
  ApiPropertyOptional,
  type ApiPropertyOptions,
} from '@nestjs/swagger';
import {
  Allow,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
} from 'class-validator';
import { PageQuery } from '../../../common/http/pagination.js';
import {
  TICKET_CATEGORIES,
  TICKET_PRIORITIES,
  TICKET_STATUSES,
} from '../support.rules.js';

// Texts are checked and cut by the service with the legacy rules and wording
// (support_private.clean: subject 140, message 5000, ...); the limits here only
// stop absurd requests.

/** A file a message lists: a path from an upload, or `{ path, name }`. */
export class FileRefDto {
  @ApiProperty({ example: 't/2f0c…/k3j9x0q1w2e3-shot.png' })
  path: string;

  @ApiPropertyOptional({
    description: 'Name shown for the file (at most 120 characters)',
  })
  name?: string;
}

const FILES_DOC: ApiPropertyOptions = {
  type: [FileRefDto],
  description:
    'Up to 5 files uploaded to this ticket first (paths, or { path, name })',
};

/** support_open: a new ticket from the app. */
export class OpenTicketDto {
  @ApiProperty({ maxLength: 140 })
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  subject?: string;

  @ApiProperty({ maxLength: 5000 })
  @IsOptional()
  @IsString()
  @MaxLength(50_000)
  body?: string;

  @ApiPropertyOptional({ enum: TICKET_CATEGORIES, default: 'general' })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  category?: string;

  @ApiPropertyOptional({
    description: 'The club the question is about (kept if the person is in it)',
  })
  @IsOptional()
  @IsUUID()
  clubId?: string | null;
}

/** support_reply: the person writes again. */
export class ReplyDto {
  @ApiPropertyOptional({ maxLength: 5000 })
  @IsOptional()
  @IsString()
  @MaxLength(50_000)
  body?: string;

  @ApiPropertyOptional(FILES_DOC)
  @Allow()
  files?: unknown;
}

/** support_attach: files added to the person's own message right after sending it. */
export class AttachDto {
  @ApiProperty(FILES_DOC)
  @Allow()
  files?: unknown;
}

/** The private link token of a website ticket (from the Contact us form). */
export class WebTokenDto {
  @ApiProperty({ description: 'The 64-character link token' })
  @IsString()
  @MaxLength(200)
  token: string;
}

/** support_web_open: the website's Contact us form. */
export class WebOpenDto {
  @ApiProperty({ maxLength: 80 })
  @IsOptional()
  @IsString()
  @MaxLength(1000)
  name?: string;

  @ApiProperty({ maxLength: 160 })
  @IsOptional()
  @IsString()
  @MaxLength(1000)
  email?: string;

  @ApiProperty({ maxLength: 140 })
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  subject?: string;

  @ApiProperty({ maxLength: 5000 })
  @IsOptional()
  @IsString()
  @MaxLength(50_000)
  body?: string;

  @ApiPropertyOptional({ enum: TICKET_CATEGORIES, default: 'general' })
  @IsOptional()
  @IsString()
  @MaxLength(200)
  category?: string;

  @ApiPropertyOptional({ maxLength: 30 })
  @IsOptional()
  @IsString()
  @MaxLength(1000)
  phone?: string;

  @ApiPropertyOptional({
    description: 'A field people never see: only robots fill it in',
  })
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  website?: string;
}

export class WebReplyDto extends WebTokenDto {
  @ApiPropertyOptional({ maxLength: 5000 })
  @IsOptional()
  @IsString()
  @MaxLength(50_000)
  body?: string;

  @ApiPropertyOptional(FILES_DOC)
  @Allow()
  files?: unknown;
}

export class WebAttachDto extends WebTokenDto {
  @ApiProperty({ description: 'The message the files belong to' })
  @IsUUID()
  messageId: string;

  @ApiProperty(FILES_DOC)
  @Allow()
  files?: unknown;
}

/** A website ticket's file (the token stays out of the address, so out of logs). */
export class WebFileDto extends WebTokenDto {
  @ApiProperty({ example: 't/2f0c…/k3j9x0q1w2e3-shot.png' })
  @IsString()
  @MaxLength(400)
  path: string;
}

/** The multipart form of an upload from the website. */
export class WebUploadDto extends WebTokenDto {}

/** admin_support_reply: support answers, optionally moving the ticket. */
export class AdminReplyDto {
  @ApiPropertyOptional({ maxLength: 5000 })
  @IsOptional()
  @IsString()
  @MaxLength(50_000)
  body?: string;

  @ApiPropertyOptional(FILES_DOC)
  @Allow()
  files?: unknown;

  @ApiPropertyOptional({
    enum: TICKET_STATUSES,
    nullable: true,
    description:
      'Where to leave the ticket (default: open and in progress move to waiting on user)',
  })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  status?: string | null;
}

/** admin_support_set: a ticket's state and priority. */
export class AdminSetDto {
  @ApiPropertyOptional({ enum: TICKET_STATUSES, nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  status?: string | null;

  @ApiPropertyOptional({ enum: TICKET_PRIORITIES, nullable: true })
  @IsOptional()
  @IsString()
  @MaxLength(40)
  priority?: string | null;
}

export class AdminTicketsQuery extends PageQuery {}
